"""VRYX FINANCE AI Streamlit application."""
from __future__ import annotations

import json
import streamlit as st

from modules.fin_schema_audit import inspect_live_schema

from modules.fin_upload_engine import (
    SOURCE_TYPES,
    get_companies,
    get_engine,
    get_periods,
    inspect_frame,
    read_upload,
    register_upload,
)

st.set_page_config(
    page_title="VRYX FINANCE AI",
    page_icon="📊",
    layout="wide",
    initial_sidebar_state="expanded",
)

st.markdown("""
<style>
.stApp {background:#080808;color:#F5F0E6;}
[data-testid="stSidebar"] {background:#11100D;border-right:1px solid #9B7B35;}
h1,h2,h3 {color:#D8B45A !important;}
div.stButton > button[kind="primary"] {background:#B18A36;color:#080808;border:0;font-weight:700;}
div[data-testid="stMetric"] {background:#15130F;border:1px solid #6F5729;padding:14px;border-radius:10px;}
.vryx-sub {color:#B7A77F;letter-spacing:2px;font-size:12px;}
</style>
""", unsafe_allow_html=True)

st.markdown('<div class="vryx-sub">INTELLIGENT FINANCIAL REPORTING</div>', unsafe_allow_html=True)
st.title("VRYX FINANCE AI")
st.caption("Upload • Extract • Validate • Correct • Reprocess • Report")

engine = get_engine()

with st.sidebar:
    st.markdown("## VRYX FINANCE AI")
    page = st.radio(
        "Workspace",
        ["Upload Centre", "Upload History", "System Status"],
        label_visibility="collapsed",
    )
    st.divider()
    st.caption("No reversal entries. Corrections use new upload versions.")

if page == "System Status":
    st.subheader("System connection and schema audit")
    if engine is None:
        st.warning("DATABASE_URL is not configured in Streamlit secrets.")
    else:
        try:
            audit = inspect_live_schema(engine)
            st.success(f"Connected to PostgreSQL database: {audit['database']}")
            st.caption("Read-only inspection: no financial records or database objects are changed.")
            st.markdown("### Upload-related database tables")
            if audit["tables"]:
                for table_name, columns in audit["tables"].items():
                    with st.expander(f"{table_name} — {len(columns)} columns"):
                        st.dataframe(columns, use_container_width=True, hide_index=True)
            else:
                st.warning("No expected upload-related tables were found in core or ingestion.")
            st.markdown("### Version-related database routines")
            if audit["routines"]:
                st.dataframe(audit["routines"], use_container_width=True, hide_index=True)
            else:
                st.info("No ingestion routines with 'version' in the name were found.")
            missing = [
                name for name in audit["expected_tables"]
                if not any(key.endswith(f'."{name}"') for key in audit["tables"])
            ]
            if missing:
                st.warning("Expected tables not found: " + ", ".join(missing))
        except Exception as exc:
            st.error(f"Database/schema inspection failed: {exc}")
    st.stop()

if page == "Upload History":
    st.subheader("Upload history")
    if engine is None:
        st.warning("Configure DATABASE_URL to view upload history.")
    else:
        try:
            with engine.connect() as conn:
                rows = conn.exec_driver_sql("""
                    SELECT source_type, version_id, company_id,
                           financial_period_id, import_batch_id,
                           parent_version_id, version_number,
                           version_status, correction_reason, created_at, created_by
                    FROM ingestion."FN_UPLOAD_VERSION_HISTORY"
                    ORDER BY created_at DESC
                    LIMIT 200
                """).mappings().all()
            if rows:
                st.dataframe([dict(r) for r in rows], use_container_width=True, hide_index=True)
            else:
                st.info("No uploads have been registered yet.")
        except Exception as exc:
            st.error(f"Could not load upload history: {exc}")
    st.stop()

st.subheader("Upload Centre")
st.write("Upload a Trial Balance or Journal Entry/Voucher file. The original file is retained and each corrected upload receives a new version.")

if engine is None:
    st.warning("Database is not connected. Add DATABASE_URL to Streamlit app secrets before saving uploads.")
    st.code('DATABASE_URL = "postgresql+psycopg://USER:PASSWORD@HOST/DB?sslmode=require"')
    st.stop()

try:
    companies = get_companies(engine)
except Exception as exc:
    st.error(f"Could not load company master data: {exc}")
    st.stop()

if not companies:
    st.info("No active companies exist yet. Create a company record in the Company Master before uploading.")
    st.stop()

company_labels = {f'{c["company_code"]} — {c["company_name"]}': c["company_id"] for c in companies}
company_label = st.selectbox("Company", list(company_labels))
company_id = company_labels[company_label]

try:
    periods = get_periods(engine, company_id)
except Exception as exc:
    st.error(f"Could not load financial periods: {exc}")
    st.stop()

if not periods:
    st.info("No financial periods exist for this company. Create a financial period before uploading.")
    st.stop()

period_labels = {
    f'{p["period_code"]} — {p["period_name"]} ({p["period_start_date"]} to {p["period_end_date"]}) [{p["status"]}]': p
    for p in periods
}
period_label = st.selectbox("Financial period", list(period_labels))
period = period_labels[period_label]

upload_type_label = st.radio(
    "What are you uploading?",
    list(SOURCE_TYPES),
    horizontal=True,
)
source_type = SOURCE_TYPES[upload_type_label]

uploaded = st.file_uploader(
    "Choose your original accounting file",
    type=["csv", "xlsx", "xls", "pdf", "png", "jpg", "jpeg"],
    help="No VRYX-specific template is required. The first worksheet is inspected for Excel files.",
)

correction_reason = st.text_input(
    "Correction reason (required for a corrected upload)",
    placeholder="Example: Corrected account codes and debit/credit amounts",
)
created_by = st.text_input("Uploaded by", placeholder="Accountant or user identifier")

if uploaded is not None:
    file_bytes = uploaded.getvalue()
    frame, read_message = read_upload(uploaded)
    st.markdown("### File inspection")
    st.write(f"**File:** {uploaded.name}  ·  **Size:** {len(file_bytes):,} bytes")

    extracted = None
    if frame is not None:
        inspection = inspect_frame(frame, source_type)
        extracted = {
            **inspection,
            "columns": list(frame.columns),
            "preview": frame.head(100).where(frame.head(100).notna(), None).to_dict(orient="records"),
        }
        m1, m2, m3 = st.columns(3)
        m1.metric("Rows detected", inspection["rows"])
        m2.metric("Debit total", inspection["debit_total"])
        m3.metric("Credit total", inspection["credit_total"])
        st.write("**Detected column mapping**")
        st.json(inspection["mapping"])
        if inspection["issues"]:
            for issue in inspection["issues"]:
                st.warning(issue)
        if inspection["balanced"]:
            st.success("Debit and credit totals match in this extracted preview.")
        else:
            st.warning("Debit and credit totals do not match, or one side is missing. Review before processing.")
        st.dataframe(frame.head(100), use_container_width=True)
    else:
        st.warning(read_message)
        extracted = {
            "rows": 0,
            "debit_total": "0",
            "credit_total": "0",
            "balanced": False,
            "extraction_status": "OCR_OR_PDF_EXTRACTION_PENDING",
            "extraction_message": read_message,
            "preview": [],
        }

    st.divider()
    st.markdown("### Register upload version")
    st.caption("Saving retains the original file, creates an import batch and registers the next version. It does not post journals or create reversal entries.")

    is_correction = st.checkbox("This is a corrected/replacement upload for an existing company and period")
    can_save = bool(created_by.strip()) and (not is_correction or bool(correction_reason.strip()))

    if st.button("Save upload and register version", type="primary", disabled=not can_save):
        try:
            result = register_upload(
                engine,
                company_id=company_id,
                financial_period_id=str(period["financial_period_id"]),
                source_type=source_type,
                file_name=uploaded.name,
                mime_type=uploaded.type or "application/octet-stream",
                file_bytes=file_bytes,
                extracted_payload=extracted,
                created_by=created_by.strip(),
                correction_reason=correction_reason.strip() or None,
            )
            st.success(f"Upload saved as Version {result['version_number']}.")
            st.json(result)
            st.info("The original file is preserved. No GL posting or reversal entry was created.")
        except Exception as exc:
            st.error(f"Upload was not registered: {exc}")
else:
    st.info("Choose a TB or JE/JV file to inspect its structure before saving.")
