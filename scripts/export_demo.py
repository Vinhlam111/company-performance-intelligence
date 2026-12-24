"""Write the data for the static demo: every answer the dashboard can ask the API for.

    PYTHONPATH=api python scripts/export_demo.py      # -> frontend/demo/data/*.json

The files are the API's own responses, so the demo shows the same SQL results without a
server or database. Only the packaging differs: one file per company, one for the SQL library,
and /compare stored as one full series plus the ranked snapshot of every possible selection.
"""
import json
import shutil
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import date
from itertools import combinations
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "api"))
from bi_api.main import app  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

OUT = ROOT / "frontend" / "demo" / "data"


def export(client: TestClient, out: Path) -> None:
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)

    def get(path: str):
        response = client.get(path)
        response.raise_for_status()
        return response.json()

    def save(name: str, content) -> None:
        (out / f"{name}.json").write_text(json.dumps(content, ensure_ascii=False, separators=(",", ":")))

    companies = [c for c in get("/api/companies") if c["last_year"] is not None]
    save("companies", companies)
    quality = get("/api/data-quality")
    save("data-quality", quality)
    queries = get("/api/queries")
    save("queries", {"list": queries, "results": {q["id"]: get(f"/api/queries/{q['id']}/run") for q in queries}})
    for ticker in (tickers := [c["ticker"] for c in companies]):
        company = {"insights": get(f"/api/companies/{ticker}/insights")}
        sources = company["sources"] = {}
        for basis in ("annual", "quarterly"):
            rows = get(f"/api/companies/{ticker}/performance?basis={basis}")
            company[f"performance-{basis}"] = rows
            company[f"segments-{basis}"] = get(f"/api/companies/{ticker}/segments?basis={basis}")
            for r in rows:
                quarter = r.get("fiscal_quarter")
                sources[f"{r['fiscal_year']}-{quarter}" if quarter else str(r["fiscal_year"])] = get(
                    f"/api/companies/{ticker}/sources?fiscal_year={r['fiscal_year']}"
                    + (f"&fiscal_quarter={quarter}" if quarter else ""))
        save(ticker, company)

    def compare(chosen):
        return get("/api/compare?" + "&".join(f"tickers={t}" for t in chosen))
    picks = [chosen for n in range(2, len(tickers) + 1) for chosen in combinations(tickers, n)]
    with ThreadPoolExecutor(4) as pool:
        snapshots = [answer["snapshot"] for answer in pool.map(compare, picks)]
    save("compare", {"series": compare(tickers)["series"] if picks else [],
                     "snapshots": {"-".join(chosen): s for chosen, s in zip(picks, snapshots)}})
    save("about", {"exported": date.today().isoformat(),
                   "latest_filing": max(c["latest_filing"] for c in quality["coverage"])})
    files = list(out.iterdir())
    print(f"{len(files)} files, {sum(f.stat().st_size for f in files) / 1e6:.1f} MB")


if __name__ == "__main__":
    with TestClient(app) as api:
        export(api, OUT)
