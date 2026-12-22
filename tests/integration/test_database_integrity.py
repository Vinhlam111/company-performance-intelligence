"""The schema itself must refuse bad data, whatever code is writing to it."""
import pytest
from psycopg import errors


def ids(db):
    return db.execute("""SELECT company_id, period_id, filing_id, metric_id, source_id, value, unit, xbrl_tag, run_id
                         FROM financial_observations LIMIT 1""").fetchone()


def insert(db, row):
    db.execute("""INSERT INTO financial_observations
        (company_id, period_id, filing_id, metric_id, source_id, value, unit, xbrl_tag, run_id)
        VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)""", row)


def test_duplicate_observation_rejected(db):
    with pytest.raises(errors.UniqueViolation):
        insert(db, ids(db))


def test_null_value_rejected(db):
    row = list(ids(db)); row[5] = None
    with pytest.raises(errors.NotNullViolation):
        insert(db, row)


def test_period_and_filing_must_belong_to_the_same_company(db):
    row = list(ids(db))
    db.execute("DELETE FROM financial_observations WHERE period_id=%s AND filing_id=%s AND metric_id=%s", row[1:4])
    insert(db, row)         # the untouched row is valid; only the company is changed below
    db.execute("DELETE FROM financial_observations WHERE period_id=%s AND filing_id=%s AND metric_id=%s", row[1:4])
    row[0] = db.execute("SELECT company_id FROM companies WHERE ticker = 'AAPL'").fetchone()[0]
    with pytest.raises(errors.ForeignKeyViolation):
        insert(db, row)


@pytest.mark.parametrize("kind, start, end, q", [
    ("quarter", "2030-01-01", "2030-06-30", 2),     # six months posing as a quarter
    ("annual", "2030-07-01", "2031-06-30", 2),      # trailing 12 months posing as a year
    ("instant", "2030-01-01", "2030-03-31", 1),     # balance sheet dates have no start
    ("ytd", "2030-01-01", "2030-03-31", 1),         # Q1 year-to-date is simply the quarter
])
def test_period_type_must_match_duration(db, kind, start, end, q):
    with pytest.raises(errors.CheckViolation):
        db.execute("""INSERT INTO reporting_periods (company_id, period_type, start_date, end_date, fiscal_year, fiscal_quarter)
                      SELECT company_id, %s, %s, %s, 2030, %s FROM companies WHERE ticker = 'TESTCO'""",
                   (kind, start, end, q))


def test_every_observation_is_traceable(db):
    assert db.execute("""SELECT count(*) FROM financial_observations o LEFT JOIN filings f USING (filing_id)
                         WHERE f.document_url IS NULL OR f.filed_date IS NULL OR o.xbrl_tag = ''""").fetchone()[0] == 0

