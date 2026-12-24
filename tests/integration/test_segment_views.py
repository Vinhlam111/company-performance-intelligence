from decimal import Decimal

import psycopg
import pytest
import synthetic
from bi_etl.load import LoadError


def rows(db):
    cur = db.execute("""SELECT segment_name, fiscal_year, revenue, revenue_share, is_comparable, revenue_growth,
                               growth_contribution, company_growth, segment_margin, profit_share
                        FROM v_segment_performance WHERE ticker = 'TESTCO'""")
    names = [d.name for d in cur.description]
    return {(r[0], r[1]): dict(zip(names, r)) for r in cur}


def test_newest_filing_supplies_the_figures(db):
    r = rows(db)
    assert r["Alpha", 2022]["revenue"] == 280_000_000          # as regrouped in the FY2023 filing, not the original 330
    assert r["Alpha", 2023]["revenue_share"] == Decimal("61.54")           # 320 / 520


def test_growth_uses_one_filing_and_adds_up(db):
    r = rows(db)
    assert r["Alpha", 2023]["revenue_growth"] == Decimal("14.29")          # 320 / 280, not 320 / 330
    assert r["Alpha", 2023]["growth_contribution"] == Decimal("9.09")      # 40 / 440
    assert r["Beta", 2023]["growth_contribution"] == Decimal("9.09")
    assert r["Beta", 2023]["company_growth"] == Decimal("18.18")           # 520 / 440


def test_growth_is_blank_after_a_reorganization_and_in_the_first_year(db):
    r = rows(db)
    for year in (2021, 2022):       # 2022 was regrouped; its 2021 comparison was not
        assert not r["Alpha", year]["is_comparable"] and r["Alpha", year]["revenue_growth"] is None


def test_loss_making_segment_is_reported(db):
    evidence = dict(db.execute("SELECT rule_code, evidence FROM v_segment_insights WHERE ticker = 'TESTCO' AND basis = 'annual' AND fiscal_year = 2021 AND segment_name = 'Beta'"))
    assert "$0.0B on revenue of $0.1B" in evidence["segment_loss"]


def test_breakdown_that_does_not_add_up_is_hidden_and_flagged(db, loader):
    broken = {**synthetic.SEGMENTS, 2021: {2021: (300, 50, 90, -10)}, 2022: {2022: (330, 110, 100, -12), 2021: (300, 50, 90, -10)}}
    try:
        loader(segments=broken)
        assert ("Alpha", 2021) not in rows(db)
        assert db.execute("SELECT count(*) FROM data_quality_issues WHERE rule_code = 'breakdown_incomplete'").fetchone()[0] == 1
    finally:
        db.rollback()
        loader()


def quarter(db, name, year, q):
    return db.execute("""SELECT revenue / 1000000, segment_profit / 1000000, revenue_growth, comparison, is_derived
                         FROM v_quarterly_segment_performance
                         WHERE ticker = 'TESTCO' AND segment_name = %s AND fiscal_year = %s AND fiscal_quarter = %s""",
                      (name, year, q)).fetchone()


def test_reported_quarter_is_not_the_year_to_date_value(db):
    assert quarter(db, "Alpha", 2023, 3) == (80, 24, Decimal("14.29"), "comparable", False)      # 80 / 70


def test_fourth_quarter_is_year_minus_nine_months(db):
    assert quarter(db, "Alpha", 2023, 4) == (90, 26, Decimal("28.57"), "comparable", True)       # 320 - 230; 90 / 70
    assert quarter(db, "Beta", 2023, 4)[:2] == (60, -6)
    assert quarter(db, "Alpha", 2022, 4)[0] == 70                       # both inputs from the regrouped 2023 filings


def test_fourth_quarter_is_blank_if_the_company_regrouped_before_the_annual_report(db, loader):
    """The 2023 10-Qs still use the old grouping, the 10-K the new one: subtracting them would mix the two."""
    old_grouping = {**synthetic.QUARTERS, 2023: {2023: [(85, 35, 24, -6), (85, 35, 25, -6), (90, 40, 26, -7), (0, 0, 0, 0)],
                                                 2022: synthetic.QUARTERS[2022][2022]}}
    try:
        loader(quarters=old_grouping)
        assert quarter(db, "Alpha", 2023, 3)[0] == 90
        assert quarter(db, "Alpha", 2023, 4) is None
        assert quarter(db, "Alpha", 2022, 4)[0] == Decimal("82.5")      # from the 2022 pair, which agrees
    finally:
        db.rollback()
        loader()


def test_swapped_tags_stop_the_load(db, loader):
    swapped = {**synthetic.QUARTERS, 2022: {2022: synthetic.QUARTERS[2022][2022], 2021: [(25, 75, 22.5, -2.5)] * 4}}
    with pytest.raises(LoadError, match="swapped_segment_tags"):
        loader(quarters=swapped)
    assert quarter(db, "Alpha", 2021, 1)[0] == 75                       # rolled back


def test_excluded_filing_is_skipped_and_reported(database, db, loader):
    accession = synthetic.accn(2022, 1)
    swapped = {**synthetic.QUARTERS, 2022: {2022: synthetic.QUARTERS[2022][2022], 2021: [(25, 75, 22.5, -2.5)] * 4}}
    with psycopg.connect(database, autocommit=True, options="-c search_path=bi") as conn:
        rows_of = "FROM segment_observations WHERE filing_id = (SELECT filing_id FROM filings WHERE accession_number = %s)"
        try:
            conn.execute("INSERT INTO segment_filing_exclusions VALUES (%s, 'business', 'tags swapped')", (accession,))
            conn.execute("DELETE " + rows_of, (accession,))
            with pytest.raises(LoadError):                              # Q2 and Q3 are still swapped
                loader(quarters=swapped)
            loader()
            assert conn.execute("SELECT count(*) " + rows_of, (accession,)).fetchone()[0] == 0
            assert conn.execute("SELECT count(*) FROM data_quality_issues WHERE rule_code = 'filer_tagging_error'").fetchone()[0] >= 1
        finally:
            conn.execute("DELETE FROM segment_filing_exclusions WHERE accession_number = %s", (accession,))
            loader()
