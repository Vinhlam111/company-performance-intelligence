# Data sources, collection strategy and ETL

## Sources

| Source | Used for |
|---|---|
| `data.sec.gov/api/xbrl/companyfacts/CIK##########.json` | Every value the company tagged in its 10-K and 10-Q filings |
| `data.sec.gov/submissions/CIK##########.json` | Filing index: form, filing date, report date, document link |
| `www.sec.gov/Archives/…` | The 10-K documents themselves, used only by `scripts/verify_against_filings.py` |

No API key is needed. SEC asks clients to identify themselves and stay under 10 requests per second; the client
sends `SEC_USER_AGENT` and limits itself to 5. Fiscal 2020 onwards is loaded, so five years of growth have a base year.

## Pipeline

1. **Extract.** Download, retry on 429/5xx with backoff, cache the raw JSON in `data/raw/`. `--offline` reuses it.
2. **Transform.** Classify periods, choose tags, collapse duplicates. Pure functions, no I/O.
3. **Validate.** Duplicates, conflicting values, units, signs, missing required metrics.
4. **Load.** `COPY` into a temporary table, then upsert. One transaction per company.
5. **Reconcile.** `sql/quality/reconciliation.sql` runs in the same transaction. An error rolls the load back.

`etl_runs` records each run; `data_quality_issues` records each finding. Re-running is safe: unchanged data gives
zero inserts and zero updates.

## Problems in the raw data, and what is done about them

| Problem | Handling |
|---|---|
| The API's `fy` and `fp` describe the *filing*, so prior-year columns carry the wrong year | Fiscal year and quarter are computed from the period's dates |
| One tag mixes 3-month, year-to-date, annual and trailing-12-month values | Type is set by length **and** fiscal position; anything else is rejected and counted |
| No separate fourth quarter is filed | Q4 = full year − nine months, in `v_quarterly_facts`, flagged `is_derived` |
| Cash flow is filed year-to-date only | Q2 = 6M − 3M and Q3 = 9M − 6M, in the same view |
| 52/53-week years end on shifting dates | Dates are stepped back a week before the month is read |
| The same concept has different tags across companies | Prioritized tags in `metric_tag_mappings` |
| Later filings restate earlier numbers | All versions kept; views use the latest filed |
| A later filing restates only one line of an old balance sheet (Tesla, 2024 quarters) | A filing with the full balance sheet is preferred, so assets, liabilities and equity always come from one document |
| A company uses its own tag instead of a standard one (NVIDIA capital expenditures before fiscal 2022) | The API leaves these out, so the value stays missing |
| Stock splits break EPS history | EPS from filings before a split is divided by the ratio in `stock_splits` |
| A metric is not tagged at all | Left missing, or calculated from an accounting identity and flagged `*_is_calculated` |

Fourth-quarter EPS is left blank. EPS uses a different share count each period, so it cannot be subtracted.

## Comparing companies

Fiscal 2026 ended in January 2026 at Walmart and NVIDIA, June at Microsoft and September at Apple. Comparisons therefore use
trailing-12-month figures, lined up by the calendar quarter that holds each fiscal quarter's midpoint.
Windows can still differ by up to about a month and a half; the dashboard shows the exact end dates.

## Adding a company

Insert one row in `companies` and one in `company_industries`, then run the load for its ticker:

```bash
PYTHONPATH=etl .venv/bin/python -m bi_etl run --tickers TICKER
```

Add a row to `metric_tag_mappings` only if the load reports a missing metric. Then run `make verify`; a new
company may word its statement rows differently, which means adding a label to the audit script.

## Segments, products and regions

The company facts API leaves these out, so `segments.py` reads the XBRL file inside each 10-K and 10-Q. There, each number points to a
context that carries dimensions such as `StatementBusinessSegmentsAxis = AmazonWebServicesSegmentMember`.

| Problem in the filings | Handling |
|---|---|
| Subtotals are tagged like parts (NVIDIA "Data Center" = "Compute" + "Networking", since 2026 "Hyperscale" and others) | Only parts listed in `company_segments` are loaded |
| Tags are renamed (`SamsClubMember`, then `SamsClubUSMember`) | `segment_dimension_mappings` allows several tags per part |
| Some filers add an "operating segments" qualifier, others do not | The qualifier is dropped; any other extra dimension excludes the fact |
| One amount appears both exact and rounded | The more precise one is kept; a true conflict stops the load |
| Companies regroup segments (Microsoft in fiscal 2025, NVIDIA's regions) | Growth uses two years from one filing, and is blank if a newer filing changed the grouping |
| Parts may not reach total revenue | At least 99% is required, else the breakdown is hidden and flagged. The remainder is reported |
| Nobody files a fourth quarter | Q4 = full year − nine months, only if both filings list the same parts, the 10-K did not regroup them after the Q3 10-Q, and no part is negative |
| A company may tag its own numbers wrongly (Tesla's Q1 2023 10-Q swaps automotive and energy revenue) | The filing is listed in `segment_filing_exclusions` with the reason and skipped. Any new swap stops the load |
| A tag could be mapped to the wrong name | `scripts/verify_segments.py` looks for each value beside its printed name |

**Adding a company:** add its parts and tags in a new migration. Without them it loads normally and shows no segment section.
