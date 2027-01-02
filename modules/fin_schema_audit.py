"""Read-only live database schema inspection for VRYX FINANCE AI."""
from __future__ import annotations

from sqlalchemy import text

TARGET_TABLES = (
    "FN_COMPANY_MASTER",
    "FN_FINANCIAL_PERIODS",
    "FN_SOURCE_DOCUMENTS",
    "FN_IMPORT_BATCHES",
    "FN_IMPORT_BATCH_DOCUMENTS",
    "FN_UPLOAD_VERSION_HISTORY",
    "FN_UPLOAD_VERSION_CHAINS",
    "FN_JV_VERSIONS",
    "FN_TB_VERSIONS",
)

def inspect_live_schema(engine) -> dict:
    """Return live database identity, target table columns and matching routines.

    This function is strictly read-only: it queries information_schema only.
    """
    with engine.connect() as conn:
        database = conn.execute(text("SELECT current_database()")).scalar_one()
        rows = conn.execute(text("""
            SELECT table_schema, table_name, column_name, data_type,
                   is_nullable, column_default
            FROM information_schema.columns
            WHERE table_schema IN ('core', 'ingestion')
              AND table_name = ANY(:table_names)
            ORDER BY table_schema, table_name, ordinal_position
        """), {"table_names": list(TARGET_TABLES)}).mappings().all()
        routines = conn.execute(text("""
            SELECT
                n.nspname AS routine_schema,
                p.proname AS routine_name,
                pg_get_function_identity_arguments(p.oid) AS arguments,
                pg_get_function_result(p.oid) AS return_type,
                p.prokind AS routine_kind
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'ingestion'
              AND p.proname = 'fn_register_upload_version'
            ORDER BY p.oid
        """)).mappings().all()

    tables: dict[str, list[dict]] = {}
    for row in rows:
        key = f'{row["table_schema"]}."{row["table_name"]}"'
        tables.setdefault(key, []).append({
            "column": row["column_name"],
            "type": row["data_type"],
            "nullable": row["is_nullable"],
            "default": row["column_default"],
        })
    return {
        "database": database,
        "tables": tables,
        "routines": [dict(r) for r in routines],
        "expected_tables": list(TARGET_TABLES),
    }
