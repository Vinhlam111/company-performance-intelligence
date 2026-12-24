"""EXTRACT: download company facts, filing indexes and XBRL instances from the SEC.

Raw files is cached on disk untouched, so a load can be re-run or audited offline.
"""
import json
import re
import time
from pathlib import Path

import httpx

BASE = "https://data.sec.gov"
MIN_INTERVAL = 0.2          # 5 requests/second; SEC's published ceiling is 10
RETRY_STATUS = {429, 500, 502, 503, 504}


class ExtractError(RuntimeError):
    pass


class SecClient:
    def __init__(self, user_agent: str, raw_dir: Path, *, offline: bool = False,
                 transport: httpx.BaseTransport | None = None, backoff: float = 1.0, min_interval: float = MIN_INTERVAL):
        self.raw_dir, self.offline, self.backoff = raw_dir, offline, backoff
        self.min_interval = min_interval
        self._last = 0.0
        self._http = httpx.Client(headers={"User-Agent": user_agent}, timeout=60, transport=transport)

    def _get(self, path: str, cache_name: str) -> dict:
        return json.loads(self._fetch(BASE + path, cache_name))

    def _fetch(self, url: str, cache_name: str, *, immutable: bool = False) -> bytes:
        """`immutable` files (accepted filings never change) are downloaded only once."""
        cache = self.raw_dir / cache_name
        if self.offline or (immutable and cache.exists()):
            if not cache.exists():
                raise ExtractError(f"offline mode: {cache} has not been downloaded yet")
            return cache.read_bytes()
        problem = ""
        for attempt in range(4):
            time.sleep(max(0.0, self.min_interval - (time.monotonic() - self._last)))
            self._last = time.monotonic()
            try:
                response = self._http.get(url)
            except httpx.TransportError as exc:
                problem = repr(exc)
            else:
                if response.status_code == 200:
                    if cache_name.endswith(".json"):
                        response.json()             # never cache a truncated or non-JSON answer
                    cache.parent.mkdir(parents=True, exist_ok=True)
                    cache.write_bytes(response.content)
                    return response.content
                problem = f"HTTP {response.status_code}"
                if response.status_code not in RETRY_STATUS:
                    break
            time.sleep(self.backoff * 2 ** attempt)
        raise ExtractError(f"GET {url} failed: {problem}")

    def company_facts(self, cik: str) -> dict:
        return self._get(f"/api/xbrl/companyfacts/CIK{cik}.json", f"companyfacts_{cik}.json")

    def instance(self, filing: dict) -> bytes:
        """The XBRL instance of one filing. Its name varies, so the folder listing is read first."""
        accession, folder = filing["accession_number"], filing["document_url"].rsplit("/", 1)[0]
        listing = json.loads(self._fetch(f"{folder}/index.json", f"instances/{accession}_index.json", immutable=True))
        names = [item["name"] for item in listing["directory"]["item"]]
        found = [n for n in names if n.endswith("_htm.xml")] or [
            n for n in names if n.endswith(".xml") and not re.search(r"_(cal|def|lab|pre)\.xml$|^FilingSummary|^R\d", n)]
        if len(found) != 1:
            raise ExtractError(f"{accession}: expected one XBRL instance, found {found}")
        return self._fetch(f"{folder}/{found[0]}", f"instances/{accession}.xml", immutable=True)

    def filings(self, cik: str, since_year: int) -> list[dict]:
        """10-K/10-Q index. Older pages are followed only as far back as needed."""
        head = self._get(f"/submissions/CIK{cik}.json", f"submissions_{cik}.json")
        pages = [head["filings"]["recent"]]
        for extra in head["filings"].get("files", []):
            if extra["filingTo"] >= f"{since_year - 1}-01-01":
                pages.append(self._get(f"/submissions/{extra['name']}", extra["name"]))
        out = []
        for page in pages:
            for accn, form, filed, report, doc in zip(
                page["accessionNumber"], page["form"], page["filingDate"],
                page["reportDate"], page["primaryDocument"], strict=True,
            ):
                if form in {"10-K", "10-K/A", "10-Q", "10-Q/A"} and report:
                    out.append({
                        "accession_number": accn, "form_type": form,
                        "filed_date": filed, "report_date": report,
                        "document_url": "https://www.sec.gov/Archives/edgar/data/"
                                        f"{int(cik)}/{accn.replace('-', '')}/{doc}",
                    })
        return out
