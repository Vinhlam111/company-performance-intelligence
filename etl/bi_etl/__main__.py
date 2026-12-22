"""Command line entry point.

    python -m bi_etl migrate
    python -m bi_etl run                    # every active company
    python -m bi_etl run --tickers AAPL     # selected companies
    python -m bi_etl run --offline          # reuse the cached SEC downloads
"""
import argparse
import sys
from datetime import date

import psycopg

from . import config, load
from .extract import SecClient
from .migrate import migrate
from .segments import parse_instance, transform_segments
from .transform import fiscal_position, transform
from .validate import validate

RECONCILIATION = config.ROOT / "sql" / "quality" / "reconciliation.sql"


def run(url: str, client: SecClient, tickers: list[str] | None, start_year: int) -> dict[str, dict]:
    """Load each company in its own transaction. A failure stops the run and is recorded."""
    summary: dict[str, dict] = {}
    with psycopg.connect(url, autocommit=True, options="-c search_path=bi") as conn:
        companies = conn.execute(
            "SELECT company_id, ticker, cik, fiscal_year_end_month FROM companies "
            "WHERE CASE WHEN %(t)s::text[] IS NULL THEN is_active ELSE ticker = ANY(%(t)s) END ORDER BY ticker",
            {"t": tickers}).fetchall()
        unknown = set(tickers or []) - {c[1] for c in companies}
        if unknown or not companies:
            raise SystemExit(f"unknown tickers: {sorted(unknown)}" if unknown else "no active companies")
        run_id = conn.execute("INSERT INTO etl_runs (tickers) VALUES (%s) RETURNING run_id",
                              ([c[1] for c in companies],)).fetchone()[0]
        try:
            for company_id, ticker, cik, fye_month in companies:
                filings = client.filings(cik, start_year)
                rules = load.tag_rules(conn, company_id)
                result = transform(client.company_facts(cik), rules, fye_month,
                                   start_year, {f["accession_number"] for f in filings})
                issues = result.issues + validate(result.observations, load.required_metrics(conn))
                segments, segment_issues = _segments(conn, client, company_id, filings, rules, fye_month, start_year)
                issues += segment_issues
                errors = [i for i in issues if i.severity == "error"]
                load.record_issues(conn, run_id, company_id, issues)    # kept even if the load is refused
                if errors:
                    raise load.LoadError(f"{ticker}: {len(errors)} validation errors, first: {errors[0].details}")
                with conn.transaction():
                    counts = load.load_company(conn, run_id, company_id, filings, result.observations)
                    counts["segment_values_written"] = load.load_segments(conn, run_id, company_id, segments)
                    conn.execute("UPDATE companies SET is_active = TRUE WHERE company_id = %s", (company_id,))
                    bad = load.reconcile(conn, run_id, company_id, RECONCILIATION)
                    if bad:
                        rows = conn.execute("SELECT rule_code, details FROM data_quality_issues WHERE run_id = %s "
                                            "AND company_id = %s AND severity = 'error' LIMIT 5",
                                            (run_id, company_id)).fetchall()
                        raise load.LoadError(f"{ticker}: {bad} reconciliation errors, rolled back: {rows}")
                summary[ticker] = counts
        except Exception as exc:
            conn.execute("UPDATE etl_runs SET status='failed', finished_at=now(), error_message=%s WHERE run_id=%s",
                         (str(exc)[:2000], run_id))
            raise
        totals = [sum(c[k] for c in summary.values()) for k in ("inserted", "updated", "unchanged")]
        conn.execute("UPDATE etl_runs SET status='success', finished_at=now(), rows_inserted=%s, rows_updated=%s, "
                     "rows_unchanged=%s WHERE run_id=%s", (*totals, run_id))
    return summary


def _segments(conn, client, company_id, filings, rules, fye_month, start_year):
    """Annual breakdowns from every 10-K in range. Companies without a catalogue are skipped."""
    mapping = load.segment_mapping(conn, company_id)
    observations, issues = [], []
    if mapping:
        tags = {r.xbrl_tag for r in rules}
        for filing in filings:
            if filing["form_type"] == "10-K" and fiscal_position(
                    date.fromisoformat(filing["report_date"]), fye_month)[0] >= start_year:
                found, problems = transform_segments(parse_instance(client.instance(filing), tags), rules, mapping,
                                                     fye_month, start_year, filing["accession_number"])
                observations += found
                issues += problems
    return observations, issues


def main() -> int:
    parser = argparse.ArgumentParser(prog="bi_etl", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("migrate")
    p = sub.add_parser("run")
    p.add_argument("--tickers", nargs="+", type=str.upper)
    p.add_argument("--offline", action="store_true")
    args = parser.parse_args()
    if args.command == "migrate":
        print("applied:", migrate(config.DATABASE_URL) or "nothing to do")
        return 0
    agent = "offline" if args.offline else config.sec_user_agent()
    client = SecClient(agent, config.RAW_DIR, offline=args.offline)
    for ticker, counts in run(config.DATABASE_URL, client, args.tickers, config.START_FISCAL_YEAR).items():
        print(f"{ticker:6} " + "  ".join(f"{k}={v}" for k, v in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
