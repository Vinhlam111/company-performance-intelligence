# System architecture

```mermaid
flowchart LR
  SEC[("SEC EDGAR<br/>company facts + filing index")]
  subgraph ETL["ETL · Python (etl/bi_etl)"]
    E[extract<br/>throttle, retry, cache] --> T[transform<br/>periods, tags, units] --> V[validate<br/>record checks] --> L[load<br/>staged upsert]
  end
  subgraph PG["PostgreSQL · schema bi"]
    TB[(normalized tables)] --> VW[[analytical views<br/>003_views.sql]]
    RC[reconciliation.sql]
  end
  subgraph APP["Serving"]
    API[FastAPI<br/>read-only] --> UI[React dashboard]
  end
  PBI[Power BI, optional]
  LIB[sql/analytics/*.sql]
  SEC --> E
  L --> TB
  TB --> RC -. error rolls the load back .-> L
  VW --> API
  LIB --> API
  VW -.-> PBI
```

| Layer | Responsibility | Deliberately does not |
|---|---|---|
| ETL (Python) | Fetch, decide what each number *is* (metric, period, unit), reject bad data | Calculate growth, margins or any other business metric |
| Database (SQL) | Store facts with provenance, derive quarters, calculate every metric, generate insights | Fetch data |
| API (FastAPI) | Select from views, turn rows into JSON | Do financial arithmetic |
| Dashboard (React) | Present, filter, format | Hold business rules |

**Why SQL holds the logic.** Each metric has one definition. The dashboard, the SQL library, Power BI
and an analyst in `psql` all read the same view, so they cannot disagree.

**Key decisions**

| Decision | Reason |
|---|---|
| Facts are stored per filing, never overwritten | Restatements stay visible, and "as first reported" can be recovered |
| Q4 and cash-flow quarters are derived in a view, not stored | Stored rows stay exactly what was filed |
| Plain views, not materialized | About 3,000 facts answer instantly. Materialize if the company count reaches the hundreds |
| XBRL tag mapping lives in a table | A new company or unusual tag is a data change, not a code change |
| API connections are read-only and accept no SQL text | The SQL library can only run files from the repository |

**Power BI.** Connect to PostgreSQL and import `bi.v_annual_performance`, `bi.v_quarterly_performance` and
`bi.v_business_insights`. No report file is included; the React dashboard is the visualization layer.

## Hosted demo

`scripts/export_demo.py` calls the API for every company, period, comparison and query and saves the answers as JSON.
A build with `--mode demo` reads those files (`frontend/src/demo.ts`) instead of `/api`; the components are the same.
Nothing is calculated in the demo itself.
