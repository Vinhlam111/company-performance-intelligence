from decimal import Decimal

import synthetic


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
    evidence = dict(db.execute("SELECT rule_code, evidence FROM v_segment_insights WHERE ticker = 'TESTCO' AND fiscal_year = 2021 AND segment_name = 'Beta'"))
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
