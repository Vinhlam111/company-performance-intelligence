"""Database access. The API can only read: every connection is opened read-only."""
import os

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://bi:bi@localhost:5432/bi_platform")

pool = ConnectionPool(
    DATABASE_URL, min_size=1, max_size=8, open=False,
    kwargs={
        "row_factory": dict_row, "autocommit": True,
        "options": "-c search_path=bi -c default_transaction_read_only=on -c statement_timeout=10000",
    },
)


def fetch(sql: str, params: dict | None = None) -> list[dict]:
    with pool.connection() as conn:
        return conn.execute(sql, params).fetchall()
