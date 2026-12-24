"""Read-only HTTP API. Handlers select from the SQL views; none of them do financial maths."""
from contextlib import asynccontextmanager
from decimal import Decimal
from typing import Annotated, Literal

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from .db import fetch, pool
from .sql_library import library

Basis = Literal["annual", "quarterly"]
VIEW = {"annual": "v_annual_performance", "quarterly": "v_quarterly_performance"}


class NumericJSON(JSONResponse):
    """Send NUMERIC as JSON numbers (every amount is far below 2^53, so this is exact enough)."""

    def render(self, content) -> bytes:
        return super().render(_plain(content))


def _plain(value):
    if isinstance(value, Decimal):
        return int(value) if value == value.to_integral_value() else float(value)
    if isinstance(value, dict):
        return {k: _plain(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_plain(v) for v in value]
    return value.isoformat() if hasattr(value, "isoformat") else value


@asynccontextmanager
async def lifespan(_: FastAPI):
    pool.open()
    yield
    pool.close()


app = FastAPI(title="Company Performance Intelligence API", version="0.1.0", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=["http://localhost:5173"], allow_methods=["GET"])


def reply(content) -> NumericJSON:
    return NumericJSON(content)


def company_or_404(ticker: str) -> dict:
    rows = fetch("SELECT * FROM companies WHERE ticker = upper(%(t)s) AND is_active", {"t": ticker})
    if not rows:
        raise HTTPException(404, f"No loaded company with ticker {ticker.upper()}")
    return rows[0]


@app.get("/api/health")
def health():
    return reply(fetch("""SELECT status, finished_at FROM etl_runs
                          WHERE status <> 'running' ORDER BY run_id DESC LIMIT 1"""))


@app.get("/api/companies")
def companies():
    return reply(fetch("""
        SELECT c.ticker, c.company_name, c.fiscal_year_end_month, c.fiscal_calendar_note, c.business_model_note,
               c.investor_relations_url, c.is_active, i.sector, i.industry_name,
               a.first_year, a.last_year, q.latest_quarter_end
        FROM companies c
        LEFT JOIN company_industries ci ON ci.company_id = c.company_id AND ci.is_primary
        LEFT JOIN industries i USING (industry_id)
        LEFT JOIN (SELECT company_id, min(fiscal_year) AS first_year, max(fiscal_year) AS last_year
                   FROM v_annual_financials GROUP BY company_id) a ON a.company_id = c.company_id
        LEFT JOIN (SELECT company_id, max(end_date) AS latest_quarter_end
                   FROM v_quarterly_financials GROUP BY company_id) q ON q.company_id = c.company_id
        ORDER BY c.is_active DESC, c.ticker"""))


@app.get("/api/companies/{ticker}/performance")
def performance(ticker: str, basis: Basis = "annual"):
    """Every period for one company, oldest first."""
    company = company_or_404(ticker)
    order = "fiscal_year" + (", fiscal_quarter" if basis == "quarterly" else "")
    return reply(fetch(f"SELECT * FROM {VIEW[basis]} WHERE company_id = %(c)s ORDER BY {order}",
                       {"c": company["company_id"]}))


@app.get("/api/companies/{ticker}/insights")
def insights(ticker: str):
    company = company_or_404(ticker)
    return reply(fetch("""SELECT fiscal_year, label, rule_code, tone, headline, evidence
                          FROM v_business_insights WHERE company_id = %(c)s
                          ORDER BY fiscal_year DESC, rule_code""", {"c": company["company_id"]}))


@app.get("/api/companies/{ticker}/segments")
def segments(ticker: str, basis: Basis = "annual"):
    """Revenue (and profit, where reported) by business segment, product and region, with findings."""
    company = company_or_404(ticker)
    return reply({
        "rows": fetch("""SELECT * FROM v_segment_performance_all WHERE company_id = %(c)s AND basis = %(b)s
                         ORDER BY segment_type, fiscal_year, fiscal_quarter, revenue_rank""", {"c": company["company_id"], "b": basis}),
        "insights": fetch("""SELECT fiscal_year, fiscal_quarter, segment_type, segment_name, rule_code, tone, headline, evidence
                             FROM v_segment_insights WHERE company_id = %(c)s AND basis = %(b)s
                             ORDER BY fiscal_year DESC, fiscal_quarter DESC, segment_type, rule_code, segment_name""",
                          {"c": company["company_id"], "b": basis}),
    })


@app.get("/api/companies/{ticker}/sources")
def sources(ticker: str, fiscal_year: int, fiscal_quarter: Annotated[int | None, Query(ge=1, le=4)] = None):
    """The filed facts behind one period: tag, form, filing date and link for each number.

    A quarter that was filed directly shows that one fact. A derived quarter shows its inputs."""
    company = company_or_404(ticker)
    return reply(fetch("""
        SELECT * FROM (
        SELECT m.metric_id, bool_or(f.period_type IN ('quarter', 'instant') AND f.fiscal_quarter = %(q)s)
                   OVER (PARTITION BY f.metric_code) AS filed_directly,
               m.metric_name, f.fiscal_quarter, f.metric_code, f.period_type, f.start_date, f.end_date, f.reported_value, f.unit,
               f.xbrl_tag, f.form_type, f.filed_date, f.accession_number, f.document_url
        FROM v_current_facts f INNER JOIN financial_metrics m USING (metric_code)
        WHERE f.company_id = %(c)s AND f.fiscal_year = %(y)s
          AND CASE WHEN %(q)s::int IS NULL
                   THEN f.period_type = 'annual' OR (f.period_type = 'instant' AND f.fiscal_quarter = 4)
                   ELSE f.fiscal_quarter = %(q)s
                        -- year-to-date inputs from the quarter before feed the derived quarters
                        OR (m.is_additive AND f.fiscal_quarter = %(q)s - 1
                            AND (f.period_type = 'ytd' OR f.fiscal_quarter = 1)) END
        ) candidates
        WHERE %(q)s::int IS NULL OR NOT filed_directly
              OR (period_type IN ('quarter', 'instant') AND fiscal_quarter = %(q)s)
        ORDER BY metric_id, end_date DESC, period_type""",
        {"c": company["company_id"], "y": fiscal_year, "q": fiscal_quarter}))


@app.get("/api/compare")
def compare(tickers: Annotated[list[str], Query(min_length=2, max_length=8)]):
    """Calendar-aligned trailing-12-month series, plus each company's rank among those selected."""
    wanted = sorted({t.upper() for t in tickers})
    if len(wanted) < 2:
        raise HTTPException(422, "Choose at least two different companies")
    for t in wanted:
        company_or_404(t)
    series = fetch("""
        SELECT ticker, calendar_year, calendar_quarter, fiscal_year, fiscal_quarter, start_date, end_date,
               ttm_revenue, ttm_operating_income, ttm_net_income, ttm_operating_cash_flow,
               ttm_revenue_growth, ttm_gross_margin, ttm_operating_margin, ttm_net_margin,
               ttm_opex_ratio, ttm_ocf_margin, ttm_fcf_margin
        FROM v_quarterly_performance
        WHERE ticker = ANY(%(t)s) AND ttm_revenue IS NOT NULL
        ORDER BY calendar_year, calendar_quarter, ticker""", {"t": wanted})
    snapshot = fetch("""
        WITH common AS (      -- latest calendar quarter that every selected company has reported
            SELECT calendar_year, calendar_quarter FROM v_quarterly_performance
            WHERE ticker = ANY(%(t)s) AND ttm_revenue_growth IS NOT NULL
            GROUP BY 1, 2 HAVING count(*) = cardinality(%(t)s::text[])
            ORDER BY 1 DESC, 2 DESC LIMIT 1)
        SELECT q.ticker, q.calendar_year, q.calendar_quarter, q.fiscal_year, q.fiscal_quarter, q.end_date,
               q.ttm_revenue, q.ttm_net_income, q.ttm_operating_cash_flow, q.ttm_revenue_growth,
               q.ttm_gross_margin, q.ttm_operating_margin, q.ttm_net_margin, q.ttm_opex_ratio,
               q.ttm_ocf_margin, q.ttm_fcf_margin,
               DENSE_RANK() OVER (ORDER BY q.ttm_revenue_growth DESC)   AS growth_rank,
               DENSE_RANK() OVER (ORDER BY q.ttm_operating_margin DESC) AS operating_margin_rank,
               DENSE_RANK() OVER (ORDER BY q.ttm_ocf_margin DESC NULLS LAST) AS cash_rank
        FROM v_quarterly_performance q INNER JOIN common USING (calendar_year, calendar_quarter)
        WHERE q.ticker = ANY(%(t)s) ORDER BY q.ticker""", {"t": wanted})
    return reply({"series": series, "snapshot": snapshot})


@app.get("/api/queries")
def queries():
    return reply(list(library().values()))


@app.get("/api/queries/{query_id}/run")
def run_query(query_id: str):
    query = library().get(query_id)
    if query is None:
        raise HTTPException(404, f"No query named {query_id}")
    return reply(fetch(query["sql"]))


@app.get("/api/data-quality")
def data_quality():
    """Findings from the latest successful run of each company, with totals."""
    return reply({
        "coverage": fetch("""
            SELECT c.ticker, count(*) AS observations, count(DISTINCT o.filing_id) AS filings,
                   min(p.end_date) AS first_period, max(p.end_date) AS last_period, max(f.filed_date) AS latest_filing
            FROM financial_observations o
            INNER JOIN companies c USING (company_id)
            INNER JOIN reporting_periods p USING (period_id)
            INNER JOIN filings f USING (filing_id)
            GROUP BY c.ticker ORDER BY c.ticker"""),
        "issues": fetch("""
            WITH latest AS (
                SELECT c.company_id, max(r.run_id) AS run_id
                FROM companies c INNER JOIN etl_runs r ON c.ticker = ANY(r.tickers)
                WHERE r.status = 'success' GROUP BY c.company_id)
            SELECT c.ticker, i.severity, i.rule_code, i.details
            FROM data_quality_issues i INNER JOIN latest USING (company_id, run_id)
            INNER JOIN companies c USING (company_id)
            ORDER BY CASE i.severity WHEN 'error' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END, c.ticker, i.rule_code"""),
    })
