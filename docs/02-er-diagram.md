# Database ER diagram

```mermaid
erDiagram
  companies ||--o{ company_industries : "classified as"
  industries ||--o{ company_industries : ""
  companies ||--o{ company_segments : "reports by"
  company_segments ||--|{ segment_dimension_mappings : "tagged as"
  company_segments ||--o{ segment_observations : has
  reporting_periods ||--o{ segment_observations : covers
  filings ||--o{ segment_observations : contains
  companies ||--o{ stock_splits : ""
  companies ||--o{ filings : files
  companies ||--o{ reporting_periods : "has fiscal"
  financial_statements ||--|{ financial_metrics : groups
  financial_metrics ||--|{ metric_tag_mappings : "found under"
  companies |o--o{ metric_tag_mappings : "may override"
  reporting_periods ||--o{ financial_observations : "measured over"
  filings ||--o{ financial_observations : states
  financial_metrics ||--o{ financial_observations : "is a"
  data_sources ||--o{ financial_observations : ""
  etl_runs ||--o{ financial_observations : "loaded by"
  etl_runs ||--o{ data_quality_issues : raised

  companies { int company_id PK  text ticker UK  char cik UK  smallint fiscal_year_end_month  bool is_active }
  filings { int filing_id PK  int company_id FK  text accession_number UK  text form_type  date filed_date  date report_date  text document_url }
  reporting_periods { int period_id PK  int company_id FK  text period_type  date start_date  date end_date  smallint fiscal_year  smallint fiscal_quarter }
  financial_metrics { smallint metric_id PK  text metric_code UK  smallint statement_id FK  text unit  bool is_additive  bool is_required }
  financial_observations { bigint observation_id PK  int company_id FK  int period_id FK  int filing_id FK  smallint metric_id FK  numeric value  text unit  text xbrl_tag  int run_id FK }
```

**Grain of `financial_observations`:** one metric, for one period, as stated in one filing.

How the names in the brief map to the design:

- `financial_statements` is a lookup of the three primary statements.
- `financial_metrics` is the metric catalogue. The numbers themselves live in `financial_observations`,
  because a metric's definition and its measured values have different grains.
- `filings` was added so every number points to a document and a filing date.

**Integrity rules enforced by the database, not only by code**

| Rule | Mechanism |
|---|---|
| No duplicate facts | `UNIQUE (period_id, metric_id, filing_id)` |
| A fact's period and filing belong to the same company | Composite foreign keys that include `company_id` |
| A six-month figure cannot be stored as a quarter | `CHECK` on period length by `period_type` |
| One set of dates per fiscal quarter | `UNIQUE (company_id, period_type, fiscal_year, fiscal_quarter)` |
| Missing is not zero | `value NOT NULL`: a missing value is an absent row |
| One primary industry per company | Partial unique index |

`company_segments` lists the parts of each breakdown (business, product, geographic), `segment_dimension_mappings` how each is
tagged over time, and `segment_observations` one value per part, metric, year and filing. They are separate from
`financial_observations` so that a segment value can never be added to a company total.