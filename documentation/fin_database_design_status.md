# Database Design Status

Database name: `vryx_finance_ai`

Proposed PostgreSQL schemas:
- `core`
- `ingestion`
- `accounting`
- `reporting`
- `ai`
- `audit`
- `admin`

All physical table names must use the `FN_` prefix.

## Required design work before database creation

- Complete ERD
- Full data dictionary
- Primary and foreign keys
- Company-aware composite foreign keys
- Unique and check constraints
- Index strategy
- Journal balancing and posting controls
- Currency and exchange-rate model
- Source-document provenance
- Audit and version history
- Migration and rollback strategy
- JV and TB import test cases

This document is a design checklist, not an approved executable schema.
