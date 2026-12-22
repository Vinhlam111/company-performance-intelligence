"""Apply db/migrations/*.sql once each, in order."""
from pathlib import Path

import psycopg

MIGRATIONS = Path(__file__).resolve().parents[2] / "db" / "migrations"


def migrate(url: str) -> list[str]:
    applied = []
    with psycopg.connect(url) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS public.schema_migrations "
                     "(name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        done = {r[0] for r in conn.execute("SELECT name FROM public.schema_migrations")}
        for path in sorted(MIGRATIONS.glob("*.sql")):
            if path.name not in done:
                conn.execute(path.read_text())
                conn.execute("INSERT INTO public.schema_migrations (name) VALUES (%s)", (path.name,))
                applied.append(path.name)
    return applied
