# Company Performance Intelligence

An interactive business intelligence platform that answers "how is this company really doing?" using figures the
companies filed with the SEC. **PostgreSQL does the analysis**; Python loads the data, FastAPI serves it, React shows it.

![Company overview](docs/screenshots/01-company-overview.png)

**Coverage:** Apple, Microsoft, Amazon, Tesla, Walmart, Alphabet, Meta and NVIDIA, fiscal 2020 to the latest quarter.
More than 8,000 filed values from 227 quarterly and annual reports.

Each company is also split by business segment, product and region, for example AWS, iPhone or China, by year and by quarter.

## What it demonstrates

- **SQL as the analytical engine.** Growth, margins, trailing-12-month figures, rankings and the written insights are all
  [SQL views](db/migrations/003_views.sql). Fourteen [documented queries](sql/analytics) can be read and run inside the dashboard.
- **Careful data engineering.** Filings contain no fourth quarter, stack cash flow year-to-date and label prior-year columns
  with the wrong year. [How each problem is handled](docs/03-data-sources-and-collection.md).
- **Traceable numbers.** Each value keeps its XBRL tag, form, filing date and a link to the document.
- **Checked results.** A separate script looks up the current-period values of every filing in the printed
  document, by row label. Prior-period columns that filings repeat are not looked up again. All match:
  [697 of 697 values from 52 annual reports](docs/verification.md),
  [3,105 of 3,105 values from 175 quarterly reports](docs/verification-quarterly.md) and
  4,274 of 4,274 segment, product and region values ([annual](docs/verification-segments.md),
  [quarterly](docs/verification-segments-quarterly.md)).

![Where revenue comes from](docs/screenshots/08-segments.png)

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

The first load downloads about 600 MB of filings and takes a few minutes. Later runs reuse them.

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
| [Findings and recommendations](docs/07-findings.md) | Verification: [10-K](docs/verification.md), [10-Q](docs/verification-quarterly.md), segments [10-K](docs/verification-segments.md), [10-Q](docs/verification-segments-quarterly.md) |

## Hosted demo

`make demo` saves every answer the API can give for the loaded companies to `frontend/demo/data` and builds a static
site in `frontend/dist-demo`. The numbers are the same SQL results; they are a snapshot, and the footer shows its date.
Any static host can serve the folder. To use GitHub Pages:

1. Under Settings > Pages, choose **GitHub Actions** as the source. A private repository needs a paid GitHub plan for this.
2. Under Actions > demo, choose **Run workflow**.

After loading newer filings, run `make demo` again, commit `frontend/demo`, and rerun the workflow.

## Tests

The tests use an invented company with round numbers, so each expected result can be worked out by hand. They cover
period classification, tag choice, duplicates, rollback on failed reconciliation, database constraints, the growth and
margin formulas, insight rules, all SQL scripts, the API and the demo export.

## Roadmap

1. **MVP (done):** three companies, full pipeline, dashboard, audit.
2. **All eight companies (done):** loaded and audited; quarterly reports added to the audit.
3. **Segments (done):** revenue and profit by segment, product and region, by year and quarter, from the XBRL inside each 10-K and 10-Q.
4. **Hosted demo (done):** a static copy of the dashboard that needs no server or database.

## Limits

- Fourth-quarter and most quarterly cash-flow figures are derived by subtraction. EPS for the fourth quarter is left blank.
- "Operating expenses" follows each company's own presentation, so the ratio is best read as a trend.
- NVIDIA's capital expenditures are missing before fiscal 2022, and for some later quarters. It used its own XBRL tag then, which the SEC API leaves out. The dashboard shows "n/a".
- Meta switched between gross and net capital expenditures. The versions differ by less than 1%.
- Fourth-quarter segment figures are derived, and left blank if the company regrouped its segments between the third-quarter and annual reports.
- Some splits are annual only: regions at Apple, Amazon and (mostly) Walmart. Tesla's product split starts in Q3 of fiscal 2022.
- Growth is left blank where a company regrouped its segments, because the year before is not comparable.
- Segment profit is operating income, except at Tesla, which reports gross profit by segment. Walmart has no company-wide product split.
- A breakdown is shown if its parts reach at least 99% of revenue, and the remainder is stated. The largest are Walmart's membership income before fiscal 2023 and Alphabet's hedging gains.
- When a filing restates only part of an old balance sheet, the original complete one is used.

Source: SEC EDGAR. For analysis and education, not investment advice.
