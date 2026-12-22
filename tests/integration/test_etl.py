import copy

import pytest
import synthetic
from bi_etl.load import LoadError


def scalar(db, sql, *args):
    return db.execute(sql, args).fetchone()[0]


def test_reload_is_idempotent(db, loader):
    before = scalar(db, "SELECT count(*) FROM financial_observations")
    counts = loader()["TESTCO"]
    assert counts["inserted"] == counts["updated"] == 0 and counts["unchanged"] == before
    db.rollback()
    assert scalar(db, "SELECT count(*) FROM financial_observations") == before


def test_trailing_twelve_month_trap_never_reaches_the_database(db):
    assert scalar(db, "SELECT count(*) FROM financial_observations WHERE value = 999000000") == 0


def test_values_survive_the_pipeline_exactly(db):
    for year, rows in synthetic.BOOKS.items():
        got = scalar(db, "SELECT revenue FROM v_annual_financials WHERE ticker='TESTCO' AND fiscal_year=%s", year)
        assert got == sum(r[0] for r in rows) * synthetic.M


def test_failed_reconciliation_rolls_everything_back(db, loader):
    facts = copy.deepcopy(synthetic.company_facts())
    gaap = facts["facts"]["us-gaap"]
    gaap["Liabilities"] = {"units": {"USD": [
        {**e, "val": 1} for e in gaap["Assets"]["units"]["USD"]]}}           # assets 1000M <> 1 + 400M
    before = scalar(db, "SELECT count(*) FROM financial_observations")
    db.rollback()
    with pytest.raises(LoadError, match="balance_sheet_identity"):
        loader(facts)
    assert scalar(db, "SELECT count(*) FROM financial_observations") == before
    assert scalar(db, "SELECT status FROM etl_runs ORDER BY run_id DESC LIMIT 1") == "failed"
