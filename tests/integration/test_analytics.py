"""Every expected number below can be worked out by hand from synthetic.BOOKS."""
from pathlib import Path

import pytest

SQL_FILES = sorted((Path(__file__).parents[2] / "sql" / "analytics").glob("*.sql"))


def col(db, view, columns, where):
    return db.execute(f"SELECT {columns} FROM {view} WHERE ticker='TESTCO' AND {where}").fetchall()


def test_q4_is_full_year_minus_nine_months(db):
    # FY2023 = 520M, nine months = 370M
    assert col(db, "v_quarterly_facts", "value, is_derived",
               "metric_code='revenue' AND fiscal_year=2023 AND fiscal_quarter=4") == [(150_000_000, True)]


def test_cash_flow_quarters_are_unstacked_from_year_to_date(db):
    rows = col(db, "v_quarterly_facts", "value", "metric_code='operating_cash_flow' AND fiscal_year=2023 ORDER BY fiscal_quarter")
    assert [int(r[0]) // 10**6 for r in rows] == [20, 10, 15, 25]


def test_quarters_add_up_to_the_year(db):
    assert db.execute("""
        SELECT count(*) FROM v_current_facts f
        JOIN (SELECT ticker, metric_code, fiscal_year, sum(value) s FROM v_quarterly_facts GROUP BY 1,2,3) q
          USING (ticker, metric_code, fiscal_year)
        WHERE f.period_type = 'annual' AND f.is_additive AND f.value <> q.s""").fetchone()[0] == 0


def test_annual_growth_and_margins(db):
    # 2022: 440 vs 400. 2023: 520 vs 440; operating income 80; opex = 208 - 80 = 128 vs 88
    assert [tuple(map(float, r)) for r in col(db, "v_annual_performance",
            "revenue_growth, gross_margin, operating_margin, opex_growth, net_margin", "fiscal_year>=2022 ORDER BY fiscal_year")] == [
        (10.0, 40.0, 20.0, 10.0, 10.0), (18.18, 40.0, 15.38, 45.45, 7.69)]


def test_first_year_has_no_growth_rather_than_zero(db):
    assert col(db, "v_annual_performance", "revenue_growth", "fiscal_year=2021") == [(None,)]


def test_growth_is_null_across_a_missing_year(db):
    db.execute("DELETE FROM reporting_periods WHERE fiscal_year=2022 AND company_id=(SELECT company_id FROM companies WHERE ticker='TESTCO')")
    assert col(db, "v_annual_performance", "revenue_growth", "fiscal_year=2023") == [(None,)]
    assert col(db, "v_quarterly_performance", "revenue_growth, ttm_revenue", "fiscal_year=2023 AND fiscal_quarter=1") == [(None, None)]


def test_missing_input_gives_null_not_zero(db):
    db.execute("""DELETE FROM financial_observations WHERE metric_id=(SELECT metric_id FROM financial_metrics WHERE metric_code='cost_of_revenue')""")
    assert col(db, "v_annual_performance", "gross_profit, gross_margin", "fiscal_year=2023") == [(None, None)]


def test_quarterly_growth_ttm_and_running_total(db):
    # Q1 2023: 120 vs Q4 2022 110 (+9.09%) and vs Q1 2022 110; TTM = 110*3 + 120 = 450
    row = col(db, "v_quarterly_performance", "revenue_growth_qoq, revenue_growth, ttm_revenue, revenue_ytd, revenue_rolling_avg_4q",
              "fiscal_year=2023 AND fiscal_quarter=1")[0]
    assert tuple(map(float, row)) == (9.09, 9.09, 450e6, 120e6, 112.5e6)
    assert col(db, "v_quarterly_performance", "revenue_ytd", "fiscal_year=2023 AND fiscal_quarter=3") == [(370_000_000,)]


def test_liabilities_fall_back_to_the_accounting_identity(db):
    assert col(db, "v_annual_financials", "total_liabilities, total_liabilities_is_calculated", "fiscal_year=2023") == [(600_000_000, True)]


def test_eps_is_put_on_one_split_basis(db):
    # FY2022 EPS of 4.00 was filed before the 2-for-1 split; FY2023 was filed after it
    assert [float(r[0]) for r in col(db, "v_annual_performance", "eps_diluted", "fiscal_year>=2022 ORDER BY fiscal_year")] == [2.0, 4.0]


def test_q4_eps_is_never_derived(db):
    assert col(db, "v_quarterly_performance", "eps_diluted", "fiscal_year=2023 AND fiscal_quarter=4") == [(None,)]


def test_restated_value_wins_and_original_is_kept(db):
    db.execute("""UPDATE financial_observations o SET value = 445000000
                  FROM filings f, financial_metrics m, reporting_periods p
                  WHERE f.filing_id=o.filing_id AND m.metric_id=o.metric_id AND p.period_id=o.period_id
                    AND m.metric_code='revenue' AND p.fiscal_year=2022 AND p.period_type='annual' AND f.filed_date > '2024-01-01'""")
    assert col(db, "v_annual_financials", "revenue", "fiscal_year=2022") == [(445_000_000,)]
    assert db.execute("""SELECT count(DISTINCT value) FROM financial_observations JOIN reporting_periods USING (period_id)
                         JOIN financial_metrics USING (metric_id)
                         WHERE metric_code='revenue' AND period_type='annual' AND fiscal_year=2022""").fetchone()[0] == 2


def test_balance_sheet_is_never_mixed_from_two_filings(db):
    # A later filing restates equity for 2022-12-31 without repeating total assets.
    db.execute("""
        INSERT INTO financial_observations (company_id, period_id, filing_id, metric_id, source_id, value, unit, xbrl_tag, run_id)
        SELECT o.company_id, o.period_id, later.filing_id, o.metric_id, o.source_id, 450000000, o.unit, o.xbrl_tag, o.run_id
        FROM financial_observations o
        JOIN reporting_periods p USING (period_id) JOIN financial_metrics m USING (metric_id)
        JOIN filings later ON later.company_id = o.company_id AND later.report_date = '2023-12-31'
        WHERE m.metric_code = 'total_equity' AND p.end_date = '2022-12-31'""")
    assert col(db, "v_annual_financials", "total_assets, total_equity, total_liabilities", "fiscal_year=2022") == [
        (1_000_000_000, 400_000_000, 600_000_000)]


def test_insights_fire_only_when_the_numbers_support_them(db):
    fired = {y: {r[0] for r in col(db, "v_business_insights", "rule_code", f"fiscal_year={y}")} for y in (2021, 2022, 2023)}
    assert fired[2021] == set()                 # no prior year, so nothing can be claimed
    assert fired[2022] == set()                 # +10% everywhere, margins flat
    assert fired[2023] == {"growth_with_margin_pressure", "opex_outpaced_revenue",
                           "cash_up_earnings_down", "growth_accelerated"}


@pytest.mark.parametrize("path", SQL_FILES, ids=lambda p: p.stem)
def test_analytics_script_runs(db, path):
    db.execute(path.read_text()).fetchall()
