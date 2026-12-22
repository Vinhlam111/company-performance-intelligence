# Company Performance Intelligence

An interactive business intelligence platform that answers "how is this company really doing?" using figures the
companies filed with the SEC. **PostgreSQL does the analysis**; Python loads the data, FastAPI serves it, React shows it.

![Company overview](docs/screenshots/01-company-overview.png)

**Status: MVP.** Apple, Microsoft and Walmart are loaded, fiscal 2020 to the latest quarter. They were chosen for their
different fiscal calendars and margin structures. Amazon, Tesla, Alphabet, Meta and NVIDIA are configured but not yet verified.

## What it demonstrates

- **SQL as the analytical engine.** Growth, margins, trailing-12-month figures, rankings and the written insights are all
  [SQL views](db/migrations/003_views.sql). Eleven [documented queries](sql/analytics) can be read and run inside the dashboard.
- **Careful data engineering.** Filings contain no fourth quarter, stack cash flow year-to-date and label prior-year columns
  with the wrong year. [How each problem is handled](docs/03-data-sources-and-collection.md).
- **Traceable numbers.** Each value keeps its XBRL tag, form, filing date and a link to the document.
- **Checked results.** A separate script looks up each annual value in the printed 10-K:
  [272 of 272 match, across 21 filings](docs/verification.md).

| Compare companies | SQL library |
|---|---|
| ![Comparison](docs/screenshots/03-company-comparison.png) | ![SQL library](docs/screenshots/04-sql-library.png) |

More: [quarterly view](docs/screenshots/02-quarterly-view.png) · [data quality](docs/screenshots/05-data-quality.png) · [dark mode](docs/screenshots/06-dark-mode.png) · [mobile](docs/screenshots/07-mobile.png)

## Run it

You need Python 3.13, Node 22 and Docker (or your own PostgreSQL 16).

```bash
cp .env.example .env
```

Open `.env` and set `SEC_USER_AGENT` to a name and contact address. The SEC asks automated clients to identify themselves.

```bash
make setup db etl
```

Then start each of these in its own terminal and open http://localhost:5173.

```bash
make api
```

```bash
make web
```

`make test` runs the tests in a separate database, `bi_platform_test`. `make verify` repeats the filing audit.

## Documentation

| | |
|---|---|
| [Architecture](docs/01-architecture.md) | [ER diagram](docs/02-er-diagram.md) |
| [Data sources and ETL](docs/03-data-sources-and-collection.md) | [Data dictionary](docs/04-data-dictionary.md) |
| [SQL analytics](docs/05-sql-analytics-plan.md) | [Wireframe](docs/06-wireframe.md) |
| [Findings and recommendations](docs/07-findings.md) | [Verification report](docs/verification.md) |

## Tests

The tests use an invented company with round numbers, so each expected result can be worked out by hand. They cover
period classification, tag choice, duplicates, rollback on failed reconciliation, database constraints, the growth and
margin formulas, insight rules, all SQL scripts and the API.

## Roadmap

1. **MVP (done):** three companies, full pipeline, dashboard, audit.
2. **All eight companies:** load, audit and review tag mappings for the other five.
3. **Depth:** segment data from filing-level XBRL, hosted demo.

## Limits

- Fourth-quarter and most quarterly cash-flow figures are derived by subtraction. EPS for the fourth quarter is left blank.
- "Operating expenses" follows each company's own presentation, so the ratio is best read as a trend.
- The filing audit covers annual values. Quarterly values are checked by reconciliation, not against printed 10-Qs.

Source: SEC EDGAR. For analysis and education, not investment advice.
