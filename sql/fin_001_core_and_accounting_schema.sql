-- VRYX FINANCE AI
-- Migration: fin_001_core_and_accounting_schema.sql
-- Purpose: Initial core, ingestion, accounting, reporting, AI, audit and admin schema.
-- PostgreSQL / Neon. Idempotent creation; no existing rows are deleted.
-- Apply only to database: vryx_finance_ai
-- Table names are deliberately quoted to preserve uppercase FN_ naming.

BEGIN;

CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS ingestion;
CREATE SCHEMA IF NOT EXISTS accounting;
CREATE SCHEMA IF NOT EXISTS reporting;
CREATE SCHEMA IF NOT EXISTS ai;
CREATE SCHEMA IF NOT EXISTS audit;
CREATE SCHEMA IF NOT EXISTS admin;

-- CORE: reference and company setup
CREATE TABLE IF NOT EXISTS core."FN_CURRENCIES" (
  currency_code CHAR(3) PRIMARY KEY,
  currency_name VARCHAR(100) NOT NULL,
  decimal_places SMALLINT NOT NULL DEFAULT 2 CHECK (decimal_places BETWEEN 0 AND 6),
  is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS core."FN_COUNTRIES" (
  country_code CHAR(2) PRIMARY KEY,
  country_name VARCHAR(100) NOT NULL UNIQUE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS core."FN_COMPANY_MASTER" (
  company_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_code VARCHAR(30) NOT NULL UNIQUE,
  company_name VARCHAR(255) NOT NULL,
  legal_name VARCHAR(255),
  registration_number VARCHAR(100),
  country_code CHAR(2) REFERENCES core."FN_COUNTRIES"(country_code),
  functional_currency CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  tax_registration_number VARCHAR(100),
  address_text TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE (company_id, company_code)
);

CREATE TABLE IF NOT EXISTS core."FN_FINANCIAL_PERIODS" (
  financial_period_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  period_code VARCHAR(40) NOT NULL,
  period_name VARCHAR(120) NOT NULL,
  period_type VARCHAR(20) NOT NULL CHECK (period_type IN ('MONTH','QUARTER','HALF_YEAR','YEAR','CUSTOM')),
  reporting_month SMALLINT CHECK (reporting_month BETWEEN 1 AND 12),
  reporting_year SMALLINT NOT NULL CHECK (reporting_year BETWEEN 1900 AND 2200),
  period_start_date DATE NOT NULL,
  period_end_date DATE NOT NULL,
  report_date DATE,
  status VARCHAR(20) NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','UNDER_REVIEW','APPROVED','CLOSED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (period_end_date >= period_start_date),
  UNIQUE (company_id, period_code),
  UNIQUE (company_id, financial_period_id)
);

-- INGESTION: source files, import batches and immutable source versions
CREATE TABLE IF NOT EXISTS ingestion."FN_SOURCE_DOCUMENTS" (
  source_document_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID REFERENCES core."FN_COMPANY_MASTER"(company_id),
  document_type VARCHAR(20) NOT NULL CHECK (document_type IN ('JOURNAL','TRIAL_BALANCE','SUPPORTING','OTHER')),
  original_file_name VARCHAR(500) NOT NULL,
  mime_type VARCHAR(150),
  file_extension VARCHAR(20),
  file_size_bytes BIGINT CHECK (file_size_bytes >= 0),
  sha256_hash CHAR(64),
  storage_kind VARCHAR(20) NOT NULL DEFAULT 'BYTEA' CHECK (storage_kind IN ('BYTEA','OBJECT_STORAGE','EXTERNAL')),
  file_content BYTEA,
  storage_uri TEXT,
  uploaded_by VARCHAR(255),
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((storage_kind = 'BYTEA' AND (file_content IS NOT NULL OR storage_uri IS NULL))
      OR (storage_kind <> 'BYTEA' AND file_content IS NULL)),
  UNIQUE (source_document_id, company_id)
);

CREATE TABLE IF NOT EXISTS ingestion."FN_IMPORT_BATCHES" (
  import_batch_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID REFERENCES core."FN_FINANCIAL_PERIODS"(financial_period_id),
  source_document_id UUID NOT NULL REFERENCES ingestion."FN_SOURCE_DOCUMENTS"(source_document_id),
  import_type VARCHAR(20) NOT NULL CHECK (import_type IN ('JOURNAL','TRIAL_BALANCE')),
  source_system VARCHAR(150),
  source_file_version INTEGER NOT NULL DEFAULT 1 CHECK (source_file_version > 0),
  batch_status VARCHAR(30) NOT NULL DEFAULT 'UPLOADED'
    CHECK (batch_status IN ('UPLOADED','EXTRACTING','MAPPING','VALIDATING','READY','REJECTED','SUPERSEDED','ERROR')),
  reporting_month SMALLINT CHECK (reporting_month BETWEEN 1 AND 12),
  reporting_year SMALLINT CHECK (reporting_year BETWEEN 1900 AND 2200),
  detected_company_name VARCHAR(255),
  detected_report_date DATE,
  uploaded_by VARCHAR(255),
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  notes TEXT,
  UNIQUE (company_id, import_batch_id),
  UNIQUE (source_document_id, source_file_version)
);

CREATE TABLE IF NOT EXISTS ingestion."FN_IMPORT_BATCH_VERSIONS" (
  import_version_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  import_batch_id UUID NOT NULL REFERENCES ingestion."FN_IMPORT_BATCHES"(import_batch_id),
  version_number INTEGER NOT NULL CHECK (version_number > 0),
  parent_version_id UUID REFERENCES ingestion."FN_IMPORT_BATCH_VERSIONS"(import_version_id),
  change_reason TEXT,
  source_checksum CHAR(64),
  extracted_payload JSONB,
  created_by VARCHAR(255),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  is_current BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE (import_batch_id, version_number),
  UNIQUE (import_batch_id, import_version_id)
);

-- ACCOUNTING: chart of accounts, journals and trial balance snapshots
CREATE TABLE IF NOT EXISTS accounting."FN_ACCOUNT_TYPES" (
  account_type_code VARCHAR(30) PRIMARY KEY,
  account_type_name VARCHAR(100) NOT NULL UNIQUE,
  normal_balance CHAR(1) NOT NULL CHECK (normal_balance IN ('D','C')),
  statement_class VARCHAR(30) NOT NULL CHECK (statement_class IN ('ASSET','LIABILITY','EQUITY','INCOME','EXPENSE','OTHER'))
);

CREATE TABLE IF NOT EXISTS accounting."FN_CHART_OF_ACCOUNTS" (
  gl_account_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  gl_account_code VARCHAR(50) NOT NULL,
  gl_account_name VARCHAR(255) NOT NULL,
  account_type_code VARCHAR(30) NOT NULL REFERENCES accounting."FN_ACCOUNT_TYPES"(account_type_code),
  parent_gl_account_id UUID,
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  is_control_account BOOLEAN NOT NULL DEFAULT FALSE,
  allow_posting BOOLEAN NOT NULL DEFAULT TRUE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (company_id, gl_account_code),
  UNIQUE (company_id, gl_account_id),
  FOREIGN KEY (company_id, parent_gl_account_id)
    REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(company_id, gl_account_id)
);

CREATE TABLE IF NOT EXISTS accounting."FN_ACCOUNT_MAPPINGS" (
  account_mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  gl_account_id UUID NOT NULL,
  framework_code VARCHAR(30) NOT NULL,
  statement_code VARCHAR(40) NOT NULL,
  line_code VARCHAR(60) NOT NULL,
  valid_from DATE,
  valid_to DATE,
  mapping_source VARCHAR(20) NOT NULL DEFAULT 'USER'
    CHECK (mapping_source IN ('USER','AI_SUGGESTED','SYSTEM')),
  confidence NUMERIC(5,2) CHECK (confidence BETWEEN 0 AND 100),
  is_approved BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id, gl_account_id)
    REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(company_id, gl_account_id),
  CHECK (valid_to IS NULL OR valid_from IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS accounting."FN_JOURNAL_HEADERS" (
  journal_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID NOT NULL,
  import_batch_id UUID REFERENCES ingestion."FN_IMPORT_BATCHES"(import_batch_id),
  import_version_id UUID REFERENCES ingestion."FN_IMPORT_BATCH_VERSIONS"(import_version_id),
  journal_number VARCHAR(100) NOT NULL,
  journal_date DATE NOT NULL,
  description TEXT,
  source_reference VARCHAR(150),
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  status VARCHAR(20) NOT NULL DEFAULT 'IMPORTED'
    CHECK (status IN ('IMPORTED','VALIDATED','POSTED','REVERSED','SUPERSEDED')),
  version_number INTEGER NOT NULL DEFAULT 1 CHECK (version_number > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id, financial_period_id)
    REFERENCES core."FN_FINANCIAL_PERIODS"(company_id, financial_period_id),
  UNIQUE (company_id, journal_id)
);

CREATE TABLE IF NOT EXISTS accounting."FN_JOURNAL_LINES" (
  journal_line_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL,
  journal_id UUID NOT NULL,
  line_number INTEGER NOT NULL CHECK (line_number > 0),
  gl_account_id UUID NOT NULL,
  line_description TEXT,
  debit_amount NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (debit_amount >= 0),
  credit_amount NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (credit_amount >= 0),
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  source_row_number INTEGER,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((debit_amount > 0 AND credit_amount = 0) OR (credit_amount > 0 AND debit_amount = 0)),
  FOREIGN KEY (company_id, journal_id)
    REFERENCES accounting."FN_JOURNAL_HEADERS"(company_id, journal_id),
  FOREIGN KEY (company_id, gl_account_id)
    REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(company_id, gl_account_id),
  UNIQUE (journal_id, line_number)
);

CREATE TABLE IF NOT EXISTS accounting."FN_TB_SNAPSHOTS" (
  tb_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID NOT NULL,
  import_batch_id UUID REFERENCES ingestion."FN_IMPORT_BATCHES"(import_batch_id),
  import_version_id UUID REFERENCES ingestion."FN_IMPORT_BATCH_VERSIONS"(import_version_id),
  snapshot_version INTEGER NOT NULL DEFAULT 1 CHECK (snapshot_version > 0),
  as_of_date DATE NOT NULL,
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  status VARCHAR(20) NOT NULL DEFAULT 'IMPORTED'
    CHECK (status IN ('IMPORTED','VALIDATED','SUPERSEDED','APPROVED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id, financial_period_id)
    REFERENCES core."FN_FINANCIAL_PERIODS"(company_id, financial_period_id),
  UNIQUE (company_id, financial_period_id, snapshot_version),
  UNIQUE (company_id, tb_id)
);

CREATE TABLE IF NOT EXISTS accounting."FN_TB_LINES" (
  tb_line_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL,
  tb_id UUID NOT NULL,
  gl_account_id UUID NOT NULL,
  source_account_code VARCHAR(80),
  source_account_name VARCHAR(255),
  opening_debit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (opening_debit >= 0),
  opening_credit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (opening_credit >= 0),
  period_debit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (period_debit >= 0),
  period_credit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (period_credit >= 0),
  closing_debit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (closing_debit >= 0),
  closing_credit NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (closing_credit >= 0),
  source_row_number INTEGER,
  FOREIGN KEY (company_id, tb_id)
    REFERENCES accounting."FN_TB_SNAPSHOTS"(company_id, tb_id),
  FOREIGN KEY (company_id, gl_account_id)
    REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(company_id, gl_account_id),
  UNIQUE (tb_id, gl_account_id)
);

CREATE TABLE IF NOT EXISTS accounting."FN_PROCESSING_RUNS" (
  processing_run_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID NOT NULL,
  run_number INTEGER NOT NULL CHECK (run_number > 0),
  run_type VARCHAR(20) NOT NULL CHECK (run_type IN ('JOURNAL_TO_GL','TB_TO_FS','REPROCESS','RECONCILIATION')),
  import_batch_id UUID REFERENCES ingestion."FN_IMPORT_BATCHES"(import_batch_id),
  import_version_id UUID REFERENCES ingestion."FN_IMPORT_BATCH_VERSIONS"(import_version_id),
  tb_id UUID REFERENCES accounting."FN_TB_SNAPSHOTS"(tb_id),
  run_status VARCHAR(20) NOT NULL DEFAULT 'STARTED'
    CHECK (run_status IN ('STARTED','SUCCEEDED','FAILED','CANCELLED')),
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  completed_at TIMESTAMPTZ,
  initiated_by VARCHAR(255),
  validation_summary JSONB,
  error_details JSONB,
  FOREIGN KEY (company_id, financial_period_id)
    REFERENCES core."FN_FINANCIAL_PERIODS"(company_id, financial_period_id),
  UNIQUE (company_id, financial_period_id, run_number)
);

CREATE TABLE IF NOT EXISTS accounting."FN_GENERAL_LEDGER_ENTRIES" (
  gl_entry_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID NOT NULL,
  processing_run_id UUID NOT NULL REFERENCES accounting."FN_PROCESSING_RUNS"(processing_run_id),
  journal_id UUID REFERENCES accounting."FN_JOURNAL_HEADERS"(journal_id),
  journal_line_id UUID REFERENCES accounting."FN_JOURNAL_LINES"(journal_line_id),
  gl_account_id UUID NOT NULL,
  posting_date DATE NOT NULL,
  description TEXT,
  debit_amount NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (debit_amount >= 0),
  credit_amount NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (credit_amount >= 0),
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id, financial_period_id)
    REFERENCES core."FN_FINANCIAL_PERIODS"(company_id, financial_period_id),
  FOREIGN KEY (company_id, gl_account_id)
    REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(company_id, gl_account_id),
  CHECK ((debit_amount > 0 AND credit_amount = 0) OR (credit_amount > 0 AND debit_amount = 0))
);

-- REPORTING: framework configuration, statement versions, lines and approvals
CREATE TABLE IF NOT EXISTS reporting."FN_ACCOUNTING_FRAMEWORKS" (
  framework_code VARCHAR(30) PRIMARY KEY,
  framework_name VARCHAR(150) NOT NULL UNIQUE,
  jurisdiction VARCHAR(100),
  version_label VARCHAR(80),
  is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS reporting."FN_STATEMENT_DEFINITIONS" (
  statement_definition_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  framework_code VARCHAR(30) NOT NULL REFERENCES reporting."FN_ACCOUNTING_FRAMEWORKS"(framework_code),
  statement_code VARCHAR(40) NOT NULL,
  statement_name VARCHAR(150) NOT NULL,
  statement_type VARCHAR(30) NOT NULL CHECK (statement_type IN ('BALANCE_SHEET','INCOME_STATEMENT','CASH_FLOW','EQUITY','RETAINED_EARNINGS','EBITDA','OTHER')),
  display_order INTEGER NOT NULL DEFAULT 0,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE (framework_code, statement_code)
);

CREATE TABLE IF NOT EXISTS reporting."FN_STATEMENT_RUNS" (
  statement_run_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID NOT NULL,
  processing_run_id UUID REFERENCES accounting."FN_PROCESSING_RUNS"(processing_run_id),
  framework_code VARCHAR(30) NOT NULL REFERENCES reporting."FN_ACCOUNTING_FRAMEWORKS"(framework_code),
  statement_version INTEGER NOT NULL CHECK (statement_version > 0),
  run_status VARCHAR(30) NOT NULL DEFAULT 'DRAFT'
    CHECK (run_status IN ('DRAFT','REVISED','PENDING_APPROVAL','APPROVED','REOPENED','SUPERSEDED')),
  generated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  generated_by VARCHAR(255),
  source_basis VARCHAR(20) CHECK (source_basis IN ('ACCRUAL','CASH','UNKNOWN')),
  is_current BOOLEAN NOT NULL DEFAULT TRUE,
  notes TEXT,
  FOREIGN KEY (company_id, financial_period_id)
    REFERENCES core."FN_FINANCIAL_PERIODS"(company_id, financial_period_id),
  UNIQUE (company_id, financial_period_id, framework_code, statement_version),
  UNIQUE (company_id, financial_period_id, statement_run_id)
);

CREATE TABLE IF NOT EXISTS reporting."FN_STATEMENT_LINES" (
  statement_line_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  statement_run_id UUID NOT NULL REFERENCES reporting."FN_STATEMENT_RUNS"(statement_run_id),
  statement_code VARCHAR(40) NOT NULL,
  line_code VARCHAR(60) NOT NULL,
  line_label VARCHAR(255) NOT NULL,
  parent_line_code VARCHAR(60),
  display_order INTEGER NOT NULL DEFAULT 0,
  current_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  comparative_amount NUMERIC(20,4),
  currency_code CHAR(3) REFERENCES core."FN_CURRENCIES"(currency_code),
  calculation_method VARCHAR(30) NOT NULL DEFAULT 'MAPPED'
    CHECK (calculation_method IN ('MAPPED','FORMULA','MANUAL_ADJUSTMENT','AI_PROPOSED')),
  UNIQUE (statement_run_id, statement_code, line_code)
);

CREATE TABLE IF NOT EXISTS reporting."FN_ACCOUNTANT_APPROVALS" (
  accountant_approval_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL,
  financial_period_id UUID NOT NULL,
  statement_run_id UUID NOT NULL,
  approval_status VARCHAR(20) NOT NULL CHECK (approval_status IN ('PENDING','APPROVED','REJECTED','REOPENED','WITHDRAWN')),
  accountant_user VARCHAR(255) NOT NULL,
  decision_at TIMESTAMPTZ,
  comments TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id, financial_period_id, statement_run_id)
    REFERENCES reporting."FN_STATEMENT_RUNS"(company_id, financial_period_id, statement_run_id)
);

CREATE TABLE IF NOT EXISTS reporting."FN_REPORT_ARTIFACTS" (
  report_artifact_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  statement_run_id UUID REFERENCES reporting."FN_STATEMENT_RUNS"(statement_run_id),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  report_type VARCHAR(40) NOT NULL,
  file_name VARCHAR(500) NOT NULL,
  mime_type VARCHAR(150),
  file_content BYTEA,
  storage_uri TEXT,
  generated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  generated_by VARCHAR(255),
  watermark_applied BOOLEAN NOT NULL DEFAULT TRUE,
  CHECK (file_content IS NOT NULL OR storage_uri IS NOT NULL)
);

-- AI: extraction and suggestions are advisory, never silently posted
CREATE TABLE IF NOT EXISTS ai."FN_AI_EXTRACTION_RUNS" (
  ai_extraction_run_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_document_id UUID NOT NULL REFERENCES ingestion."FN_SOURCE_DOCUMENTS"(source_document_id),
  model_provider VARCHAR(100),
  model_name VARCHAR(150),
  prompt_version VARCHAR(50),
  run_status VARCHAR(20) NOT NULL CHECK (run_status IN ('STARTED','SUCCEEDED','FAILED')),
  extracted_text TEXT,
  extracted_data JSONB,
  confidence_score NUMERIC(5,2) CHECK (confidence_score BETWEEN 0 AND 100),
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  completed_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS ai."FN_AI_ACCOUNT_SUGGESTIONS" (
  ai_suggestion_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  import_batch_id UUID NOT NULL REFERENCES ingestion."FN_IMPORT_BATCHES"(import_batch_id),
  source_account_code VARCHAR(80),
  source_account_name VARCHAR(255),
  suggested_gl_account_id UUID REFERENCES accounting."FN_CHART_OF_ACCOUNTS"(gl_account_id),
  confidence_score NUMERIC(5,2) CHECK (confidence_score BETWEEN 0 AND 100),
  rationale TEXT,
  review_status VARCHAR(20) NOT NULL DEFAULT 'PENDING'
    CHECK (review_status IN ('PENDING','ACCEPTED','REJECTED','MODIFIED')),
  reviewed_by VARCHAR(255),
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- AUDIT and ADMIN
CREATE TABLE IF NOT EXISTS audit."FN_AUDIT_EVENTS" (
  audit_event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID REFERENCES core."FN_COMPANY_MASTER"(company_id),
  actor VARCHAR(255),
  action_type VARCHAR(80) NOT NULL,
  entity_schema VARCHAR(63) NOT NULL,
  entity_table VARCHAR(63) NOT NULL,
  entity_id UUID,
  old_values JSONB,
  new_values JSONB,
  reason TEXT,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  request_id UUID
);

CREATE TABLE IF NOT EXISTS audit."FN_ADJUSTMENT_AUDIT" (
  adjustment_audit_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  financial_period_id UUID REFERENCES core."FN_FINANCIAL_PERIODS"(financial_period_id),
  statement_run_id UUID REFERENCES reporting."FN_STATEMENT_RUNS"(statement_run_id),
  adjustment_type VARCHAR(40) NOT NULL,
  description TEXT NOT NULL,
  before_values JSONB,
  after_values JSONB,
  reason TEXT NOT NULL,
  requested_by VARCHAR(255) NOT NULL,
  reviewed_by VARCHAR(255),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  reviewed_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS admin."FN_APPLICATION_USERS" (
  application_user_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email VARCHAR(320) NOT NULL UNIQUE,
  display_name VARCHAR(200),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_login_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS admin."FN_USER_COMPANY_ROLES" (
  user_company_role_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  application_user_id UUID NOT NULL REFERENCES admin."FN_APPLICATION_USERS"(application_user_id),
  company_id UUID NOT NULL REFERENCES core."FN_COMPANY_MASTER"(company_id),
  role_code VARCHAR(40) NOT NULL CHECK (role_code IN ('ADMIN','ACCOUNTANT','REVIEWER','VIEWER')),
  granted_by VARCHAR(320),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (application_user_id, company_id, role_code)
);

-- Useful indexes
CREATE INDEX IF NOT EXISTS "IX_FN_FINANCIAL_PERIODS_COMPANY_DATES"
  ON core."FN_FINANCIAL_PERIODS"(company_id, period_start_date, period_end_date);
CREATE INDEX IF NOT EXISTS "IX_FN_IMPORT_BATCHES_COMPANY_PERIOD"
  ON ingestion."FN_IMPORT_BATCHES"(company_id, financial_period_id, uploaded_at DESC);
CREATE INDEX IF NOT EXISTS "IX_FN_JOURNAL_HEADERS_COMPANY_DATE"
  ON accounting."FN_JOURNAL_HEADERS"(company_id, journal_date);
CREATE INDEX IF NOT EXISTS "IX_FN_JOURNAL_LINES_ACCOUNT"
  ON accounting."FN_JOURNAL_LINES"(company_id, gl_account_id);
CREATE INDEX IF NOT EXISTS "IX_FN_TB_LINES_ACCOUNT"
  ON accounting."FN_TB_LINES"(company_id, gl_account_id);
CREATE INDEX IF NOT EXISTS "IX_FN_GL_ACCOUNT_DATE"
  ON accounting."FN_GENERAL_LEDGER_ENTRIES"(company_id, gl_account_id, posting_date);
CREATE INDEX IF NOT EXISTS "IX_FN_PROCESSING_RUNS_PERIOD"
  ON accounting."FN_PROCESSING_RUNS"(company_id, financial_period_id, started_at DESC);
CREATE INDEX IF NOT EXISTS "IX_FN_STATEMENT_RUNS_PERIOD"
  ON reporting."FN_STATEMENT_RUNS"(company_id, financial_period_id, generated_at DESC);
CREATE INDEX IF NOT EXISTS "IX_FN_AUDIT_EVENTS_ENTITY"
  ON audit."FN_AUDIT_EVENTS"(entity_schema, entity_table, entity_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS "IX_FN_AI_EXTRACTION_SOURCE"
  ON ai."FN_AI_EXTRACTION_RUNS"(source_document_id, started_at DESC);

-- Seed safe, generic accounting reference values (idempotent)
INSERT INTO accounting."FN_ACCOUNT_TYPES"
  (account_type_code, account_type_name, normal_balance, statement_class)
VALUES
  ('ASSET','Assets','D','ASSET'),
  ('LIABILITY','Liabilities','C','LIABILITY'),
  ('EQUITY','Equity','C','EQUITY'),
  ('REVENUE','Revenue','C','INCOME'),
  ('EXPENSE','Expenses','D','EXPENSE'),
  ('OTHER_INCOME','Other income','C','INCOME'),
  ('OTHER_EXPENSE','Other expenses','D','EXPENSE')
ON CONFLICT (account_type_code) DO NOTHING;

INSERT INTO reporting."FN_ACCOUNTING_FRAMEWORKS"
  (framework_code, framework_name, jurisdiction, version_label)
VALUES
  ('IFRS','International Financial Reporting Standards','International','Current'),
  ('UAE_LOCAL','UAE local statutory reporting','United Arab Emirates','Configurable')
ON CONFLICT (framework_code) DO NOTHING;

COMMIT;

-- IMPORTANT DESIGN NOTES
-- 1. Imported source files and import versions are retained for audit/reprocessing.
-- 2. Reprocessing creates new processing_run_id and statement_version values.
-- 3. Accountant approval references the exact statement_run_id/version.
-- 4. Application logic must prevent modification/deletion of approved statement runs;
--    reopening must create an auditable new version. Database triggers/permissions
--    for this final-approval rule will be added in the next controlled migration.
-- 5. This migration creates the structural tables only. It does not fabricate company,
--    account, transaction or financial statement data.
