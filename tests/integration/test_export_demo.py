"""The demo files must hold exactly what the API answers."""
import json
import runpy
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "export_demo.py"


def test_export_holds_the_api_answers(api, tmp_path):
    runpy.run_path(str(SCRIPT))["export"](api, tmp_path / "data")
    files = {f.stem: json.loads(f.read_text()) for f in (tmp_path / "data").iterdir()}
    assert {"TESTCO", "companies", "queries", "compare", "data-quality", "about"} <= files.keys()
    company = files["TESTCO"]
    for basis in ("annual", "quarterly"):
        for part in ("performance", "segments"):
            assert company[f"{part}-{basis}"] == api.get(f"/api/companies/TESTCO/{part}?basis={basis}").json()
    assert company["insights"] == api.get("/api/companies/TESTCO/insights").json()
    assert company["sources"]["2023-4"] == api.get(
        "/api/companies/TESTCO/sources?fiscal_year=2023&fiscal_quarter=4").json() != []
    assert files["queries"]["results"].keys() == {q["id"] for q in api.get("/api/queries").json()}
