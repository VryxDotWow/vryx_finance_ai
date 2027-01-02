"""Upload and extraction services for VRYX FINANCE AI.

This module stores original source files and registers immutable JV/TB
versions using the live Neon schema established by the project's migrations.
It deliberately does not post journals, create adjustments, or create reversals.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import uuid
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from typing import Any

import pandas as pd
import streamlit as st
from sqlalchemy import create_engine, text


SUPPORTED_EXTENSIONS = ["csv", "xlsx", "xls", "pdf", "png", "jpg", "jpeg"]
SOURCE_TYPES = {"Journal Entries / Vouchers": "JOURNAL_ENTRY", "Trial Balance": "TRIAL_BALANCE"}


def get_engine():
    """Create the database engine from Streamlit secrets or an environment variable.

    Streamlit raises StreamlitSecretNotFoundError when no secrets file exists;
    handle that case so the app can still start and show its configuration page.
    """
    try:
        url = st.secrets.get("DATABASE_URL", "")
    except (FileNotFoundError, st.errors.StreamlitSecretNotFoundError):
        url = ""
    url = url or os.environ.get("DATABASE_URL", "")
    if not url:
        return None
    return create_engine(url, pool_pre_ping=True, future=True)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _normalise_column(value: Any) -> str:
    return re.sub(r"[^a-z0-9]+", "_", str(value).strip().lower()).strip("_")


def read_upload(uploaded_file) -> tuple[pd.DataFrame | None, str]:
    """Read tabular formats. PDF/image OCR is intentionally reported as pending."""
    name = uploaded_file.name
    ext = name.rsplit(".", 1)[-1].lower() if "." in name else ""
    raw = uploaded_file.getvalue()
    try:
        if ext == "csv":
            try:
                frame = pd.read_csv(pd.io.common.BytesIO(raw))
            except UnicodeDecodeError:
                frame = pd.read_csv(pd.io.common.BytesIO(raw), encoding="latin-1")
        elif ext in ("xlsx", "xls"):
            frame = pd.read_excel(pd.io.common.BytesIO(raw), sheet_name=0)
        elif ext == "pdf":
            import fitz
            doc = fitz.open(stream=raw, filetype="pdf")
            pages = [p.get_text("text") for p in doc]
            return None, "\n".join(pages).strip() or "PDF has no extractable text; OCR is required."
        elif ext in ("png", "jpg", "jpeg"):
            return None, "Image uploaded. OCR extraction is pending; no accounting data has been accepted."
        else:
            return None, f"Unsupported file extension: {ext}"
        frame.columns = [_normalise_column(c) for c in frame.columns]
        frame = frame.dropna(how="all")
        return frame, ""
    except Exception as exc:
        return None, f"Could not read file: {exc}"


def classify_columns(frame: pd.DataFrame, source_type: str) -> dict[str, str | None]:
    aliases = {
        "account_code": ["account_code", "account", "gl_account", "gl_code", "account_no", "account_number", "code"],
        "account_name": ["account_name", "account_description", "description", "account_title", "name"],
        "debit": ["debit", "debit_amount", "dr", "debit_balance"],
        "credit": ["credit", "credit_amount", "cr", "credit_balance"],
        "date": ["date", "journal_date", "transaction_date", "posting_date", "document_date"],
        "journal_number": ["journal_number", "journal_no", "jv_number", "voucher_number", "voucher_no", "reference"],
        "line_description": ["line_description", "narration", "details", "memo", "particulars"],
    }
    cols = set(frame.columns)
    found: dict[str, str | None] = {}
    for key, options in aliases.items():
        found[key] = next((x for x in options if x in cols), None)
    return found


def inspect_frame(frame: pd.DataFrame, source_type: str) -> dict[str, Any]:
    mapping = classify_columns(frame, source_type)
    issues: list[str] = []
    if not mapping["account_code"] and not mapping["account_name"]:
        issues.append("No recognisable account code or account name column was found.")
    if not mapping["debit"] and not mapping["credit"]:
        issues.append("No debit or credit amount columns were found.")
    if source_type == "JOURNAL_ENTRY" and not mapping["journal_number"]:
        issues.append("No journal/voucher reference column was identified. Confirm the mapping before processing.")
    debit_total = credit_total = Decimal("0")
    for key, target in (("debit", "debit"), ("credit", "credit")):
        col = mapping[key]
        if col:
            values = pd.to_numeric(frame[col], errors="coerce").fillna(0)
            total = Decimal(str(round(float(values.sum()), 4)))
            if target == "debit":
                debit_total = total
            else:
                credit_total = total
    return {
        "mapping": mapping,
        "rows": int(len(frame)),
        "debit_total": str(debit_total),
        "credit_total": str(credit_total),
        "balanced": debit_total == credit_total,
        "issues": issues,
    }


def register_upload(
    engine,
    *,
    company_id: str,
    financial_period_id: str,
    source_type: str,
    file_name: str,
    mime_type: str,
    file_bytes: bytes,
    extracted_payload: dict[str, Any],
    created_by: str,
    correction_reason: str | None = None,
) -> dict[str, Any]:
    """Persist file, create batch, and register a new immutable upload version."""
    digest = sha256_bytes(file_bytes)
    ext = file_name.rsplit(".", 1)[-1].lower() if "." in file_name else ""
    batch_number = "IMP-" + datetime.utcnow().strftime("%Y%m%d%H%M%S%f") + "-" + uuid.uuid4().hex[:6].upper()
    payload_json = json.dumps(extracted_payload, default=str)

    with engine.begin() as conn:
        duplicate = conn.execute(text("""
            SELECT source_document_id
            FROM ingestion."FN_SOURCE_DOCUMENTS"
            WHERE company_id = :company_id AND file_sha256 = :digest
            LIMIT 1
        """), {"company_id": company_id, "digest": digest}).first()
        if duplicate:
            raise ValueError("This exact file has already been uploaded for this company. No duplicate version was created.")

        doc_id = conn.execute(text("""
            INSERT INTO ingestion."FN_SOURCE_DOCUMENTS" (
                company_id, financial_period_id, original_file_name,
                file_extension, mime_type, file_size_bytes, file_sha256,
                storage_type, file_content, uploaded_by
            )
            VALUES (
                :company_id, :period_id, :file_name,
                :extension, :mime_type, :file_size, :digest,
                'DATABASE', :file_content, :uploaded_by
            )
            RETURNING source_document_id
        """), {
            "company_id": company_id, "period_id": financial_period_id,
            "file_name": file_name, "extension": ext, "mime_type": mime_type,
            "file_size": len(file_bytes), "digest": digest,
            "file_content": file_bytes, "uploaded_by": created_by,
        }).scalar_one()

        batch_id = conn.execute(text("""
            INSERT INTO ingestion."FN_IMPORT_BATCHES" (
                company_id, financial_period_id, batch_number,
                source_type, import_status, total_documents, import_notes, created_by
            )
            VALUES (
                :company_id, :period_id, :batch_number,
                :source_type, 'UPLOADED', 1, :notes, :created_by
            )
            RETURNING import_batch_id
        """), {
            "company_id": company_id, "period_id": financial_period_id,
            "batch_number": batch_number, "source_type": source_type,
            "notes": "Original source retained. Extraction preview attached to version.",
            "created_by": created_by,
        }).scalar_one()

        conn.execute(text("""
            INSERT INTO ingestion."FN_IMPORT_BATCH_DOCUMENTS" (
                import_batch_id, source_document_id, document_sequence
            ) VALUES (:batch_id, :doc_id, 1)
        """), {"batch_id": batch_id, "doc_id": doc_id})

        version = conn.execute(text("""
            SELECT *
            FROM ingestion.fn_register_upload_version(
                :batch_id, :company_id, :period_id, :source_type,
                :reason, :created_by
            )
        """), {
            "batch_id": batch_id, "company_id": company_id,
            "period_id": financial_period_id, "source_type": source_type,
            "reason": correction_reason, "created_by": created_by,
        }).mappings().one()

        version_id = version["registered_version_id"]
        version_table = "FN_JV_VERSIONS" if source_type == "JOURNAL_ENTRY" else "FN_TB_VERSIONS"
        id_column = "jv_version_id" if source_type == "JOURNAL_ENTRY" else "tb_version_id"
        conn.execute(text(f"""
            UPDATE ingestion."{version_table}"
            SET extracted_payload = CAST(:payload AS JSONB),
                source_record_count = :record_count,
                debit_total = :debit_total,
                credit_total = :credit_total,
                is_balanced = :balanced
            WHERE {id_column} = :version_id
        """), {
            "payload": payload_json,
            "record_count": int(extracted_payload.get("rows", 0)),
            "debit_total": Decimal(extracted_payload.get("debit_total", "0")),
            "credit_total": Decimal(extracted_payload.get("credit_total", "0")),
            "balanced": bool(extracted_payload.get("balanced", False)),
            "version_id": version_id,
        })

    return {
        "source_document_id": str(doc_id),
        "import_batch_id": str(batch_id),
        "version_id": str(version_id),
        "version_number": int(version["registered_version_number"]),
        "parent_version_id": str(version["previous_version_id"]) if version["previous_version_id"] else None,
    }


def get_companies(engine) -> list[dict[str, str]]:
    with engine.connect() as conn:
        rows = conn.execute(text("""
            SELECT company_id, company_code, company_name
            FROM core."FN_COMPANY_MASTER"
            WHERE is_active = TRUE
            ORDER BY company_name
        """)).mappings().all()
    return [dict(r) for r in rows]


def get_periods(engine, company_id: str) -> list[dict[str, Any]]:
    with engine.connect() as conn:
        rows = conn.execute(text("""
            SELECT financial_period_id, period_code, period_name,
                   period_start_date, period_end_date, status
            FROM core."FN_FINANCIAL_PERIODS"
            WHERE company_id = :company_id
            ORDER BY period_start_date DESC
        """), {"company_id": company_id}).mappings().all()
    return [dict(r) for r in rows]
