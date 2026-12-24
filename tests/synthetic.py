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
                if q < 4 and year - 1 in BOOKS and tag not in CASH_FLOW:      # prior-year columns of a 10-Q
                    prior, prior_end = BOOKS[year - 1], date(year - 1, *ENDS[q - 1])
                    add(tag, date(year - 1, 3 * q - 2, 1), prior_end, prior[q - 1][i] * M, year, q)
                    if q > 1:
                        add(tag, date(year - 1, 1, 1), prior_end, sum(r[i] for r in prior[:q]) * M, year, q)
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


# filing year -> fiscal year -> (Alpha revenue, Beta revenue, Alpha profit, Beta profit), in millions.
# The FY2023 filing moves 50 of 2022 revenue from Alpha to Beta: a reorganization.
SEGMENTS = {
    2021: {2021: (300, 100, 90, -10)},
    2022: {2022: (330, 110, 100, -12), 2021: (300, 100, 90, -10)},
    2023: {2023: (320, 200, 95, -19), 2022: (280, 160, 90, -2)},
}


# The same, by quarter, for 10-Qs: filing year -> fiscal year -> [(Alpha revenue, Beta revenue, Alpha profit, Beta profit)] * 4
QUARTERS = {
    2021: {2021: [(75, 25, 22.5, -2.5)] * 4},
    2022: {2022: [(82.5, 27.5, 25, -3)] * 4, 2021: [(75, 25, 22.5, -2.5)] * 4},
    2023: {2023: [(75, 45, 22, -4), (75, 45, 23, -4), (80, 50, 24, -5), (90, 60, 26, -6)], 2022: [(70, 40, 22.5, -0.5)] * 4},
}


def instance(filing_year: int, segments: dict | None = None, quarter: int = 4, quarters: dict | None = None) -> str:
    """XBRL of the 10-K (quarter 4) or of a 10-Q, with three-month and year-to-date columns."""
    columns = []                                            # (start, end, values)
    if quarter == 4:
        columns = [(f"{y}-01-01", f"{y}-12-31", v) for y, v in (segments or SEGMENTS)[filing_year].items()]
    else:
        month, day = ENDS[quarter - 1]
        for y, rows in (quarters or QUARTERS)[filing_year].items():
            end = f"{y}-{month:02d}-{day}"
            columns.append((f"{y}-{month - 2:02d}-01", end, rows[quarter - 1]))
            if quarter > 1:
                columns.append((f"{y}-01-01", end, tuple(map(sum, zip(*rows[:quarter])))))
    contexts, facts = [], []
    for n, (start, end, (alpha, beta, alpha_profit, beta_profit)) in enumerate(columns):
        for name, revenue, profit in (("Alpha", alpha, alpha_profit), ("Beta", beta, beta_profit), ("Subtotal", 7, 7)):
            cid = f"{name}{n}"
            contexts.append(f"""<context id="{cid}"><entity><identifier scheme="x">1</identifier><segment>
                <xbrldi:explicitMember dimension="srt:ConsolidationItemsAxis">us-gaap:OperatingSegmentsMember</xbrldi:explicitMember>
                <xbrldi:explicitMember dimension="us-gaap:StatementBusinessSegmentsAxis">t:{name}Member</xbrldi:explicitMember>
                </segment></entity><period><startDate>{start}</startDate><endDate>{end}</endDate></period></context>""")
            facts.append(f'<g:Revenues contextRef="{cid}" unitRef="usd" decimals="-5">{revenue * M:.0f}</g:Revenues>'
                         f'<g:OperatingIncomeLoss contextRef="{cid}" unitRef="usd" decimals="-5">{profit * M:.0f}</g:OperatingIncomeLoss>')
    return ('<xbrl xmlns="http://www.xbrl.org/2003/instance" xmlns:g="http://fasb.org/us-gaap/2023" '
            'xmlns:xbrldi="http://xbrl.org/2006/xbrldi" xmlns:iso4217="http://www.xbrl.org/2003/iso4217">'
            + "".join(contexts) + '<unit id="usd"><measure>iso4217:USD</measure></unit>' + "".join(facts) + "</xbrl>")


def transport(facts: dict | None = None, segments: dict | None = None,
              quarters: dict | None = None) -> httpx.MockTransport:
    def handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        if path.endswith("/index.json"):
            return httpx.Response(200, json={"directory": {"item": [{"name": "test_htm.xml"}, {"name": "test_lab.xml"}]}})
        if path.endswith("_htm.xml"):
            accession = path.split("/")[-2]
            return httpx.Response(200, text=instance(2000 + int(accession[12:14]), segments, int(accession[-1]), quarters))
        body = (facts or company_facts()) if "companyfacts" in request.url.path else submissions()
        return httpx.Response(200, content=json.dumps(body))
    return httpx.MockTransport(handler)
