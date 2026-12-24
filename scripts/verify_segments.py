"""Independent audit of the segment, product and region figures against the printed filings.

Like verify_against_filings.py, this reads the document a person would read and uses no XBRL
tags. A value counts as matched only if it is printed next to the right name, in one of the
three layouts companies use:
  row      "iPhone                 254,098"
  heading  "AWS" on its own line, then "Net sales  128,725" below it
  column   a table with one column per segment, value in that segment's column

    python scripts/verify_segments.py          # 10-Ks -> docs/verification-segments.md
    python scripts/verify_segments.py 10-Q     # 10-Qs -> docs/verification-segments-quarterly.md
"""
import re
import sys
from concurrent.futures import ThreadPoolExecutor

import httpx
import psycopg
from verify_against_filings import ROOT, config, html

# Names printed in the filings where they differ from ours. Everything else must appear as we show it.
PRINTED = {
    ("AAPL", "United States"): ["U.S."],
    ("AMZN", "Subscriptions"): ["Subscription services"], ("AMZN", "Advertising"): ["Advertising services"],
    ("GOOGL", "Asia Pacific"): ["APAC", "APAC revenues"],
    ("GOOGL", "Europe, Middle East and Africa"): ["EMEA", "EMEA revenues"],
    ("GOOGL", "Search and other"): ["Google Search & other"],
    ("GOOGL", "Google Network"): ["Google Network Members' properties"],
    ("GOOGL", "Subscriptions, platforms and devices"): ["Google other", "Google subscriptions, platforms, and devices"],
    ("META", "US and Canada"): ["United States and Canada"], ("META", "Other app revenue"): ["Other revenue"],
    ("MSFT", "Search and news advertising"): ["Search advertising"], ("MSFT", "Gaming"): ["XBOX"],
    ("MSFT", "Enterprise and partner services"): ["Enterprise Services"],
    ("MSFT", "Dynamics"): ["Dynamics products and cloud services"],
    ("MSFT", "Microsoft 365 Commercial"): ["Microsoft 365 Commercial products and cloud services"],
    ("MSFT", "Microsoft 365 Consumer"): ["Microsoft 365 Consumer products and cloud services"],
    ("NVDA", "China"): ["China (including Hong Kong)"], ("NVDA", "Other countries"): ["Other"],
    ("TSLA", "Other countries"): ["Other", "Other international"],
    ("TSLA", "Automotive"): ["Total automotive revenues"],
    ("TSLA", "Automotive and services"): ["Automotive segment"],
    ("TSLA", "Energy generation and storage"): ["Energy generation and storage segment"],
    ("WMT", "Sam's Club U.S."): ["Sam's Club"],
    ("WMT", "United States"): ["U.S. operations"], ("WMT", "Other countries"): ["Non-U.S. operations"],
}

FACTS = """
SELECT c.ticker, s.segment_type, s.segment_name,
       'FY' || p.fiscal_year || CASE WHEN f.form_type = '10-Q' THEN ' Q' || p.fiscal_quarter ELSE '' END, m.metric_code, o.value, f.document_url, f.accession_number
FROM segment_observations o
JOIN company_segments s USING (segment_id) JOIN filings f USING (filing_id)
JOIN reporting_periods p USING (period_id) JOIN financial_metrics m USING (metric_id)
JOIN companies c ON c.company_id = o.company_id
WHERE p.end_date = f.report_date AND f.form_type = %s
ORDER BY c.ticker, p.end_date, s.segment_type, s.segment_id, m.metric_id"""

METRIC_ROW = {"revenue": r"revenue|net sales", "operating_income": r"operating (income|loss)|income loss from operations|income from operations",
              "gross_profit": r"gross (profit|margin)"}
NUMBER = re.compile(r"\(?\$?\s*\(?\d[\d,]*(?:\.\d+)?\)?|[—–-](?=\s|$)")


def norm(text: str) -> str:
    text = re.sub(r"\(\w{1,2}\)", " ", text.lower().replace("’", "'"))      # footnote marks such as (1)
    return " ".join(re.sub(r"[^a-z0-9&' ]", " ", text).replace(" and ", " & ").split())


def tables(document: str) -> list[list[list[str]]]:
    out = []
    for table in re.findall(r"<table\b.*?</table>", document, re.S | re.I):
        rows = []
        for tr in re.findall(r"<tr\b.*?</tr>", table, re.S | re.I):
            cells = [re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", td))).strip()
                     for td in re.findall(r"<td\b.*?</td>", tr, re.S | re.I)]
            cells = [c for c in cells if c and c not in {"$", ")", "%", ")%"}]
            if cells:
                rows.append(cells)
        out.append(rows)
    return out


def amounts(cells: list[str]) -> list[str]:
    return [m.group().replace(" ", "").replace("$", "") for c in cells for m in NUMBER.finditer(c)]


def find(names: set[str], metric: str, value, doc) -> str | None:
    text = f"{abs(value) / 1_000_000:,.0f}"
    want = {f"({text}", f"({text})"} if value < 0 else {text}
    for rows in doc:
        heading, columns = "", []
        mentions_revenue = any(re.search(METRIC_ROW["revenue"], norm(r[0])) for r in rows)
        for cells in rows:
            label, numbers = norm(cells[0]), amounts(cells[1:])
            if not numbers:
                heading = label
            named = [norm(c) for c in cells]
            if any(n in names for n in named[1:]) or (len(named) > 1 and named[0] in names and not numbers):
                columns = [n for n in named if n]
            if want & set(numbers):
                if label in names and metric == "revenue":
                    return "row"
                if label in names and (not mentions_revenue or any(
                        re.search(METRIC_ROW[metric], norm(" ".join(r))) for r in rows if not amounts(r[1:]))):
                    return "row"
                if heading in names and re.search(METRIC_ROW[metric], label):
                    return "heading"
                if columns and re.search(METRIC_ROW[metric], label) or (columns and re.fullmatch(r"(year ended .*|\d{4})", label)):
                    aligned = columns[1:] if len(columns) == len(numbers) + 1 else columns     # a caption may sit above the row labels
                    if len(aligned) == len(numbers) and any(n in names and v in want for n, v in zip(aligned, numbers)):
                        return "column"
    return None


def main(form: str) -> int:
    with psycopg.connect(config.DATABASE_URL, options="-c search_path=bi") as conn:
        facts = conn.execute(FACTS, (form,)).fetchall()
    urls = sorted({f[6] for f in facts})
    with httpx.Client(headers={"User-Agent": config.sec_user_agent()}, timeout=60) as http:
        def get(url):
            response = http.get(url)
            response.raise_for_status()
            return url, tables(response.text)
        with ThreadPoolExecutor(5) as pool:
            documents = dict(pool.map(get, urls))
    missing, tally, how = [], {}, {}
    for ticker, kind, name, year, metric, value, url, accession in facts:
        names = {norm(n) for n in [name, *PRINTED.get((ticker, name), [])]}
        layout = find(names, metric, value, documents[url])
        how[layout] = how.get(layout, 0) + 1
        good, total = tally.get((ticker, year, accession, url), (0, 0))
        tally[ticker, year, accession, url] = good + bool(layout), total + 1
        if not layout:
            missing.append(f"{ticker} {year} {kind} / {name} {metric}: {value / 1_000_000:,.0f} not found beside that name in {url}")
    matched = len(facts) - len(missing)
    lines = [f"# Verification of segment figures against the filed {form} documents", "",
             "Generated by `scripts/verify_segments.py`. Each segment, product and region value for the periods a filing covers was looked up in the",
             "human-readable document, beside the printed name of that part, without using XBRL tags.", "",
             f"**{matched} of {len(facts)} values matched, across {len(urls)} filings.**", "",
             "| Company | Period | Matched | Filing |", "|---|---|---|---|"]
    lines += [f"| {t} | {y} | {g} / {n} | [{a}]({u}) |" for (t, y, a, u), (g, n) in tally.items()]
    lines += ["", "## Not matched", ""] + ([f"- {m}" for m in missing] or ["None."])
    (ROOT / "docs" / ("verification-segments.md" if form == "10-K" else "verification-segments-quarterly.md")).write_text("\n".join(lines) + "\n")
    print(f"{matched}/{len(facts)} matched across {len(urls)} filings", how, *missing, sep="\n")
    return bool(missing)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "10-K"))
