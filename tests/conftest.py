import os
import sys
from pathlib import Path

import psycopg
import pytest

sys.path.insert(0, str(Path(__file__).parent))
TEST_URL = os.getenv("TEST_DATABASE_URL", "postgresql://bi:bi@localhost:5432/bi_platform_test")
os.environ["DATABASE_URL"] = TEST_URL           # the API must never see the real database here

import synthetic  # noqa: E402
from bi_etl.__main__ import run  # noqa: E402
from bi_etl.extract import SecClient  # noqa: E402
from bi_etl.migrate import migrate  # noqa: E402


@pytest.fixture(scope="session")
def loader(tmp_path_factory):
    """Load the synthetic company (optionally with altered facts) into the test database."""
    def _load(facts=None, segments=None, quarters=None):
        client = SecClient("tests", tmp_path_factory.mktemp("raw"), transport=synthetic.transport(facts, segments, quarters), backoff=0, min_interval=0)
        return run(TEST_URL, client, ["TESTCO"], 2021)
    return _load


@pytest.fixture(scope="session")
def database(loader):
    assert "test" in TEST_URL.rsplit("/", 1)[-1], "refusing to reset a database not named *test*"
    with psycopg.connect(TEST_URL, autocommit=True) as conn:
        conn.execute("DROP SCHEMA IF EXISTS bi CASCADE; DROP TABLE IF EXISTS public.schema_migrations")
    migrate(TEST_URL)
    with psycopg.connect(TEST_URL, autocommit=True, options="-c search_path=bi") as conn:
        conn.execute("UPDATE companies SET is_active = FALSE")
        conn.execute("""INSERT INTO companies (ticker, cik, company_name, fiscal_year_end_month,
                        fiscal_calendar_note, business_model_note) VALUES ('TESTCO', %s, 'Synthetic', 12, 'x', 'x')""",
                     (synthetic.CIK,))
        # 2-for-1 split after the FY2022 10-K (Feb 2023) and before the Q1 2023 10-Q
        conn.execute("INSERT INTO stock_splits SELECT company_id, '2023-03-01', 2 FROM companies WHERE ticker='TESTCO'")
        for name in ("Alpha", "Beta"):
            conn.execute("""WITH s AS (INSERT INTO company_segments (company_id, segment_name, segment_type)
                              SELECT company_id, %(n)s, 'business' FROM companies WHERE ticker = 'TESTCO' RETURNING segment_id)
                            INSERT INTO segment_dimension_mappings SELECT segment_id, 'segment=' || %(n)s || 'Member' FROM s""", {"n": name})
    loader()
    return TEST_URL


@pytest.fixture
def db(database):
    """A connection whose changes are always rolled back."""
    with psycopg.connect(database, options="-c search_path=bi") as conn:
        yield conn
        conn.rollback()


@pytest.fixture(scope="session")
def api(database):
    # One client for all tests: the app's connection pool can be opened only once per process.
    from bi_api.main import app
    from fastapi.testclient import TestClient
    with TestClient(app) as client:
        yield client
