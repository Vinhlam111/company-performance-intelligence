import psycopg
import pytest
from bi_api.db import fetch
from bi_api.main import app
from fastapi.testclient import TestClient


@pytest.fixture(scope="module")
def api(database):
    with TestClient(app) as client:
        yield client


def test_performance_matches_the_view(api, db):
    rows = api.get("/api/companies/testco/performance").json()
    assert [r["revenue"] for r in rows] == [400e6, 440e6, 520e6]
    assert rows[0]["revenue_growth"] is None        # null reaches the client as null


def test_quarterly_performance_has_every_quarter_once(api):
    rows = api.get("/api/companies/TESTCO/performance?basis=quarterly").json()
    keys = [(r["fiscal_year"], r["fiscal_quarter"]) for r in rows]
    assert len(keys) == len(set(keys)) == 12


def test_sources_trace_a_derived_quarter_to_both_inputs(api):
    rows = api.get("/api/companies/TESTCO/sources?fiscal_year=2023&fiscal_quarter=4").json()
    revenue = {r["period_type"]: r["reported_value"] for r in rows if r["metric_code"] == "revenue"}
    assert revenue == {"annual": 520e6, "ytd": 370e6}
    assert all(r["document_url"].startswith("https://www.sec.gov/") for r in rows)


def test_segments_endpoint(api):
    body = api.get("/api/companies/TESTCO/segments").json()
    assert {r["segment_name"] for r in body["rows"]} == {"Alpha", "Beta"}
    assert "Beta made an operating loss" in {i["headline"] for i in body["insights"]}
    quarters = api.get("/api/companies/TESTCO/segments?basis=quarterly").json()["rows"]
    assert len(quarters) == 24                      # 2 parts x 12 quarters, Q4 included, none twice
    assert all(r["is_derived"] == (r["fiscal_quarter"] == 4) for r in quarters)


def test_errors_are_explicit(api):
    assert api.get("/api/companies/NOPE/performance").status_code == 404
    assert api.get("/api/companies/AAPL/performance").status_code == 404      # configured but not loaded
    assert api.get("/api/compare?tickers=TESTCO&tickers=testco").status_code == 422
    assert api.get("/api/queries/..%2f..%2fdb/run").status_code == 404


def test_query_library_exposes_and_runs_the_sql_files(api):
    items = api.get("/api/queries").json()
    assert len(items) == 14 and all(q["question"] and q["purpose"] and q["techniques"] for q in items)
    assert api.get(f"/api/queries/{items[0]['id']}/run").json()[0]["ticker"] == "TESTCO"


def test_data_quality_reports_missing_metrics(api):
    body = api.get("/api/data-quality").json()
    assert body["coverage"][0]["observations"] > 0
    assert all(i["severity"] != "error" for i in body["issues"])


def test_api_connection_is_read_only(api):
    with pytest.raises(psycopg.errors.ReadOnlySqlTransaction):
        fetch("DELETE FROM companies RETURNING 1")
