# vryx_finance_ai

VRYX FINANCE AI is a separate, GitHub-first project for importing Journal Vouchers (JV) and Trial Balances (TB), identifying companies from source documents, processing accounting data, and generating financial statements.

## Project status

**Architecture and database design phase.** The PostgreSQL physical schema is not yet finalized or deployed. SQL migration files must not be treated as production-ready until the ERD and data dictionary are approved.

## Naming conventions

- Project/repository/database: `vryx_finance_ai`
- PostgreSQL tables: uppercase `FN_` prefix
- Python files: lowercase `fin_` prefix
- SQL files: lowercase `fin_` prefix
- PostgreSQL schemas: lowercase (`core`, `ingestion`, `accounting`, `reporting`, `ai`, `audit`, `admin`)

## Proposed database

Database name: `vryx_finance_ai`

## Initial workflow

1. Upload a Journal Voucher (JV) or Trial Balance (TB).
2. Extract document contents and source metadata.
3. Identify the company from the uploaded record.
4. Match an existing company or propose a new Company Master record.
5. Identify or request the reporting date and financial period.
6. Map and validate GL accounts.
7. Process accounting data using the appropriate JV or TB route.
8. Generate supported financial statements and analysis.

Company matching must check for duplicates and uncertain matches. Original source files and extraction provenance must be preserved.

## Technology direction

- Python and Streamlit
- PostgreSQL
- Pandas / openpyxl for spreadsheet ingestion
- PDF and OCR libraries for document extraction
- LLM-assisted document understanding and account mapping
- Deterministic accounting validation and calculation

The LLM assists with interpretation; it must not invent figures or silently post accounting adjustments.

## Security

- Never commit database passwords, API keys, tokens, or confidential accounting documents.
- Use environment variables for secrets.
- Do not store production accounting files in this GitHub repository.
- Apply company-aware database constraints and role-based access controls.

## Development status

No production database or accounting engine is included in this starter scaffold. Complete and approve the ERD, data dictionary, constraints, indexes, migrations, and test plan before implementing the database.
