"""Exposes the scripts in sql/analytics/ so the dashboard can show and run them.

Only files in that folder can run. The API never accepts SQL text from a caller.
"""
import re
from functools import cache
from pathlib import Path

SQL_DIR = Path(__file__).resolve().parents[2] / "sql" / "analytics"
HEADER = re.compile(r"^-- (title|question|techniques|purpose): (.+(?:\n--\s{3,}.+)*)", re.M)


@cache
def library() -> dict[str, dict]:
    queries = {}
    for path in sorted(SQL_DIR.glob("*.sql")):
        text = path.read_text()
        meta = {k: re.sub(r"\s*\n--\s+", " ", v).strip() for k, v in HEADER.findall(text)}
        body = "\n".join(l for l in text.splitlines() if not l.startswith("--")).strip()
        queries[path.stem] = {"id": path.stem, "file": f"sql/analytics/{path.name}", **meta,
                              "techniques": [t.strip() for t in meta["techniques"].split(",")], "sql": body}
    return queries
