"""SYNTHETIC data for tests only. "TESTCO" is not a real company; its round numbers make
every expected result checkable by hand. It is loaded only into the test database."""
import json
from datetime import date

import httpx

CIK = "9999999999"
ENDS = [(3, 31), (6, 30), (9, 30), (12, 31)]


def accn(year: int, q: int) -> str:
    return f"9999999999-{(year + (q == 4)) % 100:02d}-{year % 100:02d}000{q}"


def filed(year: int, q: int) -> str:
    return f"{year + 1}-02-10" if q == 4 else f"{year}-{ENDS[q - 1][0] + 1:02d}-25"


# year -> quarterly (revenue, cost, operating income, net income, operating cash flow, capex)
BOOKS = {
    2021: [(100, 60, 20, 10, 10, 5)] * 4,
    2022: [(110, 66, 22, 11, 12, 5)] * 4,                                    # +10%, margins equal
    2023: [(120, 72, 18, 9, 20, 6), (120, 72, 18, 9, 10, 6), (130, 78, 20, 10, 15, 6), (150, 90, 24, 12, 25, 6)],
}
TAGS = ["Revenues", "CostOfRevenue", "OperatingIncomeLoss", "NetIncomeLoss",
        "NetCashProvidedByUsedInOperatingActivities", "PaymentsToAcquirePropertyPlantAndEquipment"]
CASH_FLOW = set(TAGS[4:])
M = 1_000_000


def company_facts() -> dict:
    facts: dict = {}

    def add(tag, start, end, val, year, q, unit="USD"):
        entry = {"end": end.isoformat(), "val": val, "accn": accn(year, q), "fy": year,
                 "fp": "FY" if q == 4 else f"Q{q}", "form": "10-K" if q == 4 else "10-Q", "filed": filed(year, q)}
        if start:
            entry["start"] = start.isoformat()
        facts.setdefault(tag, {"units": {}})["units"].setdefault(unit, []).append(entry)

    for year, quarters in BOOKS.items():
        jan1 = date(year, 1, 1)
        for q in range(1, 5):
            end = date(year, *ENDS[q - 1])
            q_start = date(year, 3 * q - 2, 1)
            for i, tag in enumerate(TAGS):
                total = sum(row[i] for row in quarters[:q]) * M
                if q < 4 and tag not in CASH_FLOW:
                    add(tag, q_start, end, quarters[q - 1][i] * M, year, q)   # three-month column
                if q > 1 or tag in CASH_FLOW:
                    add(tag, jan1, end, total, year, q)                       # year-to-date / annual column
                if q == 4 and year - 1 in BOOKS:                              # prior-year comparative column
                    add(tag, date(year - 1, 1, 1), date(year - 1, 12, 31),
                        sum(r[i] for r in BOOKS[year - 1]) * M, year, 4)
            for tag in ("EarningsPerShareBasic", "EarningsPerShareDiluted"):
                add(tag, jan1 if q == 4 else q_start, end, 4.0 if q == 4 else 1.0, year, q, "USD/shares")
            add("Assets", None, end, 1000 * M, year, q)
            add("StockholdersEquity", None, end, 400 * M, year, q)            # liabilities deliberately untagged
            add("CashAndCashEquivalentsAtCarryingValue", None, end, 50 * M, year, q)
    # Trap: a trailing-12-month cash flow at Q2, as some real filers include.
    add(TAGS[4], date(2022, 7, 1), date(2023, 6, 30), 999 * M, 2023, 2)
    return {"cik": int(CIK), "entityName": "TESTCO (synthetic)", "facts": {"us-gaap": facts}}


def submissions() -> dict:
    rows = [(y, q) for y in BOOKS for q in range(1, 5)]
    return {"filings": {"files": [], "recent": {
        "accessionNumber": [accn(y, q) for y, q in rows],
        "form": ["10-K" if q == 4 else "10-Q" for _, q in rows],
        "filingDate": [filed(y, q) for y, q in rows],
        "reportDate": [date(y, *ENDS[q - 1]).isoformat() for y, q in rows],
        "primaryDocument": ["test.htm"] * len(rows)}}}


def transport(facts: dict | None = None) -> httpx.MockTransport:
    def handler(request: httpx.Request) -> httpx.Response:
        body = (facts or company_facts()) if "companyfacts" in request.url.path else submissions()
        return httpx.Response(200, content=json.dumps(body))
    return httpx.MockTransport(handler)
