"""EXTRACT: download company facts and filing indexes from data.sec.gov.

Raw JSON is cached on disk untouched, so a load can be re-run or audited offline.
"""
import json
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
                 transport: httpx.BaseTransport | None = None, backoff: float = 1.0):
        self.raw_dir, self.offline, self.backoff = raw_dir, offline, backoff
        self._last = 0.0
        self._http = httpx.Client(headers={"User-Agent": user_agent}, timeout=60, transport=transport)

    def _get(self, path: str, cache_name: str) -> dict:
        cache = self.raw_dir / cache_name
        if self.offline:
            if not cache.exists():
                raise ExtractError(f"offline mode: {cache} has not been downloaded yet")
            return json.loads(cache.read_text())
        problem = ""
        for attempt in range(4):
            time.sleep(max(0.0, MIN_INTERVAL - (time.monotonic() - self._last)))
            self._last = time.monotonic()
            try:
                response = self._http.get(BASE + path)
            except httpx.TransportError as exc:
                problem = repr(exc)
            else:
                if response.status_code == 200:
                    payload = response.json()
                    cache.parent.mkdir(parents=True, exist_ok=True)
                    cache.write_text(response.text)
                    return payload
                problem = f"HTTP {response.status_code}"
                if response.status_code not in RETRY_STATUS:
                    break
            time.sleep(self.backoff * 2 ** attempt)
        raise ExtractError(f"GET {path} failed: {problem}")

    def company_facts(self, cik: str) -> dict:
        return self._get(f"/api/xbrl/companyfacts/CIK{cik}.json", f"companyfacts_{cik}.json")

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
