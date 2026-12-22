-- =============================================================================
-- 001_schema.sql  |  Core relational model (3NF)
-- Grain of the fact table: ONE value, for ONE metric, for ONE reporting period,
-- as stated in ONE filing. Restatements therefore add rows, never overwrite.
-- =============================================================================
CREATE SCHEMA IF NOT EXISTS bi;
SET search_path = bi;

-- ---------- Reference data ----------------------------------------------------
CREATE TABLE industries (
    industry_id    SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sector         TEXT NOT NULL,
    industry_name  TEXT NOT NULL,
    UNIQUE (sector, industry_name)
);

CREATE TABLE companies (
    company_id             INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ticker                 TEXT     NOT NULL UNIQUE CHECK (ticker = upper(ticker)),
    cik                    CHAR(10) NOT NULL UNIQUE CHECK (cik ~ '^[0-9]{10}$'),
    company_name           TEXT     NOT NULL,
    fiscal_year_end_month  SMALLINT NOT NULL CHECK (fiscal_year_end_month BETWEEN 1 AND 12),
    fiscal_calendar_note   TEXT     NOT NULL,   -- shown in the UI when comparing companies
    business_model_note    TEXT     NOT NULL,
    investor_relations_url TEXT,
    is_active              BOOLEAN  NOT NULL DEFAULT TRUE   -- FALSE = configured, not yet loaded
);

CREATE TABLE company_industries (               -- M:N; exactly one primary per company
    company_id   INTEGER  NOT NULL REFERENCES companies ON DELETE CASCADE,
    industry_id  SMALLINT NOT NULL REFERENCES industries,
    is_primary   BOOLEAN  NOT NULL DEFAULT FALSE,
    PRIMARY KEY (company_id, industry_id)
);
CREATE UNIQUE INDEX uq_company_primary_industry ON company_industries (company_id) WHERE is_primary;

CREATE TABLE company_segments (                 -- populated in Phase 3; see docs/02-er-diagram.md
    segment_id    INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_id    INTEGER NOT NULL REFERENCES companies ON DELETE CASCADE,
    segment_name  TEXT    NOT NULL,
    segment_type  TEXT    NOT NULL CHECK (segment_type IN ('business', 'geographic', 'product')),
    xbrl_member   TEXT,
    UNIQUE (company_id, segment_type, segment_name)
);

CREATE TABLE stock_splits (                     -- needed to put historical EPS on one basis
    company_id      INTEGER NOT NULL REFERENCES companies ON DELETE CASCADE,
    effective_date  DATE    NOT NULL,           -- first split-adjusted trading day
    split_ratio     NUMERIC(8,4) NOT NULL CHECK (split_ratio > 0),   -- 3 = 3-for-1
    PRIMARY KEY (company_id, effective_date)
);

CREATE TABLE data_sources (
    source_id    SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_code  TEXT NOT NULL UNIQUE,
    source_name  TEXT NOT NULL,
    base_url     TEXT NOT NULL,
    description  TEXT NOT NULL
);

CREATE TABLE financial_statements (             -- the three primary statements
    statement_id    SMALLINT PRIMARY KEY,
    statement_code  TEXT NOT NULL UNIQUE,
    statement_name  TEXT NOT NULL,
    period_basis    TEXT NOT NULL CHECK (period_basis IN ('duration', 'instant'))
);

CREATE TABLE financial_metrics (                -- metric catalogue / data dictionary
    metric_id      SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    metric_code    TEXT     NOT NULL UNIQUE,
    metric_name    TEXT     NOT NULL,
    statement_id   SMALLINT NOT NULL REFERENCES financial_statements,
    unit           TEXT     NOT NULL CHECK (unit IN ('USD', 'USD/shares')),
    is_additive    BOOLEAN  NOT NULL,           -- may quarters be summed / differenced?
    is_required    BOOLEAN  NOT NULL,           -- missing => data-quality issue
    definition     TEXT     NOT NULL
);

CREATE TABLE metric_tag_mappings (              -- XBRL tag -> metric; config, not code
    mapping_id  INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    metric_id   SMALLINT NOT NULL REFERENCES financial_metrics,
    company_id  INTEGER  REFERENCES companies ON DELETE CASCADE,  -- NULL = default for everyone
    taxonomy    TEXT     NOT NULL DEFAULT 'us-gaap',
    xbrl_tag    TEXT     NOT NULL,
    priority    SMALLINT NOT NULL CHECK (priority > 0),           -- 1 wins
    UNIQUE NULLS NOT DISTINCT (metric_id, company_id, taxonomy, xbrl_tag),
    UNIQUE NULLS NOT DISTINCT (metric_id, company_id, priority)
);

-- ---------- Provenance and periods ---------------------------------------------
CREATE TABLE filings (
    filing_id         INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_id        INTEGER NOT NULL REFERENCES companies ON DELETE CASCADE,
    accession_number  TEXT    NOT NULL UNIQUE CHECK (accession_number ~ '^[0-9]{10}-[0-9]{2}-[0-9]{6}$'),
    form_type         TEXT    NOT NULL CHECK (form_type IN ('10-K', '10-K/A', '10-Q', '10-Q/A')),
    filed_date        DATE    NOT NULL,
    report_date       DATE    NOT NULL,         -- period the filing covers
    document_url      TEXT    NOT NULL,
    CHECK (filed_date >= report_date),
    UNIQUE (filing_id, company_id)              -- target of the composite FK below
);
CREATE INDEX ix_filings_company_date ON filings (company_id, filed_date DESC);

CREATE TABLE reporting_periods (
    period_id        INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_id       INTEGER  NOT NULL REFERENCES companies ON DELETE CASCADE,
    period_type      TEXT     NOT NULL CHECK (period_type IN ('quarter', 'ytd', 'annual', 'instant')),
    start_date       DATE,
    end_date         DATE     NOT NULL,
    fiscal_year      SMALLINT NOT NULL CHECK (fiscal_year BETWEEN 1990 AND 2100),
    fiscal_quarter   SMALLINT NOT NULL CHECK (fiscal_quarter BETWEEN 1 AND 4),
    -- The type must agree with the actual number of days, so a year-to-date or
    -- trailing-12-month figure can never be stored as if it were a quarter.
    CONSTRAINT ck_period_duration CHECK (
        CASE period_type
            WHEN 'instant' THEN start_date IS NULL
            WHEN 'quarter' THEN start_date IS NOT NULL AND end_date - start_date + 1 BETWEEN 80 AND 100
            WHEN 'ytd'     THEN start_date IS NOT NULL AND fiscal_quarter IN (2, 3)
                            AND end_date - start_date + 1 BETWEEN 91 * fiscal_quarter - 12 AND 91 * fiscal_quarter + 12
            WHEN 'annual'  THEN start_date IS NOT NULL AND fiscal_quarter = 4
                            AND end_date - start_date + 1 BETWEEN 357 AND 378
        END),
    UNIQUE NULLS NOT DISTINCT (company_id, period_type, start_date, end_date),
    UNIQUE (company_id, period_type, fiscal_year, fiscal_quarter),
    UNIQUE (period_id, company_id)
);

-- ---------- Pipeline audit -----------------------------------------------------
CREATE TABLE etl_runs (
    run_id         INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    started_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at    TIMESTAMPTZ,
    status         TEXT    NOT NULL DEFAULT 'running' CHECK (status IN ('running', 'success', 'failed')),
    tickers        TEXT[]  NOT NULL,
    rows_inserted  INTEGER,
    rows_updated   INTEGER,
    rows_unchanged INTEGER,
    error_message  TEXT
);

-- ---------- Facts --------------------------------------------------------------
CREATE TABLE financial_observations (
    observation_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- company_id is carried so the composite FKs can prove that the period and the
    -- filing belong to the SAME company. It is constrained, not free redundancy.
    company_id      INTEGER  NOT NULL,
    period_id       INTEGER  NOT NULL,
    filing_id       INTEGER  NOT NULL,
    metric_id       SMALLINT NOT NULL REFERENCES financial_metrics,
    source_id       SMALLINT NOT NULL REFERENCES data_sources,
    value           NUMERIC(24,4) NOT NULL,     -- a missing value is an ABSENT row, never 0
    unit            TEXT     NOT NULL,
    xbrl_tag        TEXT     NOT NULL,          -- the exact tag the filer used
    run_id          INTEGER  NOT NULL REFERENCES etl_runs,
    FOREIGN KEY (period_id, company_id) REFERENCES reporting_periods (period_id, company_id) ON DELETE CASCADE,
    FOREIGN KEY (filing_id, company_id) REFERENCES filings (filing_id, company_id) ON DELETE CASCADE,
    UNIQUE (period_id, metric_id, filing_id)    -- duplicate protection; also serves period lookups
);
CREATE INDEX ix_obs_company_metric ON financial_observations (company_id, metric_id);
CREATE INDEX ix_obs_filing         ON financial_observations (filing_id);

CREATE TABLE data_quality_issues (
    issue_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id      INTEGER NOT NULL REFERENCES etl_runs ON DELETE CASCADE,
    company_id  INTEGER REFERENCES companies ON DELETE CASCADE,
    severity    TEXT    NOT NULL CHECK (severity IN ('info', 'warning', 'error')),
    rule_code   TEXT    NOT NULL,
    details     TEXT    NOT NULL
);
CREATE INDEX ix_dq_run ON data_quality_issues (run_id, severity);
