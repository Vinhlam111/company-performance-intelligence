"""LOAD: staged, idempotent, all-or-nothing per company."""
from pathlib import Path

import psycopg

from .segments import SegmentObservation
from .transform import Issue, Observation, TagRule

STAGE = """
CREATE TEMP TABLE stage (
    metric_code TEXT, period_type TEXT, start_date DATE, end_date DATE,
    fiscal_year SMALLINT, fiscal_quarter SMALLINT, accession_number TEXT,
    value NUMERIC(24,4), unit TEXT, xbrl_tag TEXT
) ON COMMIT DROP
"""

UPSERT_PERIODS = """
INSERT INTO reporting_periods (company_id, period_type, start_date, end_date, fiscal_year, fiscal_quarter)
SELECT DISTINCT %(company_id)s::int, period_type, start_date, end_date, fiscal_year, fiscal_quarter FROM stage
ON CONFLICT (company_id, period_type, start_date, end_date) DO NOTHING
"""

# INNER JOINs plus the row-count check in load_company guarantee no staged row is lost.
UPSERT_FACTS = """
WITH changed AS (
    INSERT INTO financial_observations
        (company_id, period_id, filing_id, metric_id, source_id, value, unit, xbrl_tag, run_id)
    SELECT p.company_id, p.period_id, f.filing_id, m.metric_id, src.source_id, s.value, s.unit, s.xbrl_tag, %(run_id)s
    FROM stage s
    INNER JOIN financial_metrics m ON m.metric_code = s.metric_code AND m.unit = s.unit
    INNER JOIN filings f           ON f.accession_number = s.accession_number AND f.company_id = %(company_id)s
    INNER JOIN reporting_periods p ON p.company_id = %(company_id)s AND p.period_type = s.period_type
                                  AND p.start_date IS NOT DISTINCT FROM s.start_date AND p.end_date = s.end_date
    INNER JOIN data_sources src    ON src.source_code = 'SEC_COMPANYFACTS'
    ON CONFLICT (period_id, metric_id, filing_id) DO UPDATE
        SET value = EXCLUDED.value, xbrl_tag = EXCLUDED.xbrl_tag, run_id = EXCLUDED.run_id
        WHERE (financial_observations.value, financial_observations.xbrl_tag)
              IS DISTINCT FROM (EXCLUDED.value, EXCLUDED.xbrl_tag)
    RETURNING (xmax = 0) AS inserted
)
SELECT count(*) FILTER (WHERE inserted), count(*) FILTER (WHERE NOT inserted) FROM changed
"""


UPSERT_SEGMENTS = """
INSERT INTO segment_observations
    (company_id, segment_id, period_id, filing_id, metric_id, source_id, value, unit, xbrl_tag, dimension_key, run_id)
SELECT p.company_id, %(segment_id)s, p.period_id, f.filing_id, m.metric_id, src.source_id,
       %(value)s, %(unit)s, %(xbrl_tag)s, %(dimension_key)s, %(run_id)s
FROM reporting_periods p
INNER JOIN filings f           ON f.accession_number = %(accession)s AND f.company_id = p.company_id
INNER JOIN financial_metrics m ON m.metric_code = %(metric)s
INNER JOIN data_sources src    ON src.source_code = 'SEC_XBRL_INSTANCE'
WHERE p.company_id = %(company_id)s AND p.period_type = %(period_type)s AND p.start_date = %(start)s AND p.end_date = %(end)s
ON CONFLICT (segment_id, period_id, metric_id, filing_id) DO UPDATE
    SET value = EXCLUDED.value, xbrl_tag = EXCLUDED.xbrl_tag, dimension_key = EXCLUDED.dimension_key, run_id = EXCLUDED.run_id
    WHERE (segment_observations.value, segment_observations.xbrl_tag, segment_observations.dimension_key)
          IS DISTINCT FROM (EXCLUDED.value, EXCLUDED.xbrl_tag, EXCLUDED.dimension_key)
"""


class LoadError(RuntimeError):
    pass


def tag_rules(conn: psycopg.Connection, company_id: int) -> list[TagRule]:
    rows = conn.execute("""
        SELECT m.metric_code, t.taxonomy, t.xbrl_tag,
               ROW_NUMBER() OVER (PARTITION BY m.metric_id ORDER BY t.company_id IS NULL, t.priority),
               m.unit, s.period_basis
        FROM metric_tag_mappings t
        JOIN financial_metrics m    USING (metric_id)
        JOIN financial_statements s USING (statement_id)
        WHERE t.company_id IS NULL OR t.company_id = %s""", (company_id,)).fetchall()
    return [TagRule(*row) for row in rows]


def required_metrics(conn: psycopg.Connection) -> dict[str, str]:
    return dict(conn.execute("""
        SELECT metric_code, period_basis FROM financial_metrics
        JOIN financial_statements USING (statement_id) WHERE is_required""").fetchall())


def segment_mapping(conn: psycopg.Connection, company_id: int) -> dict[str, list[tuple[int, str]]]:
    mapping: dict[str, list[tuple[int, str]]] = {}
    for key, segment_id, segment_type in conn.execute("""
        SELECT d.dimension_key, d.segment_id, s.segment_type
        FROM segment_dimension_mappings d INNER JOIN company_segments s USING (segment_id)
        WHERE s.company_id = %s ORDER BY d.segment_id""", (company_id,)):
        mapping.setdefault(key, []).append((segment_id, segment_type))
    return mapping


def segment_exclusions(conn: psycopg.Connection) -> dict[str, dict[str, str]]:
    """accession number -> {segment type: reason} for filings with wrong segment tags."""
    excluded: dict[str, dict[str, str]] = {}
    for accession, segment_type, reason in conn.execute(
            "SELECT accession_number, segment_type, reason FROM segment_filing_exclusions"):
        excluded.setdefault(accession, {})[segment_type] = reason
    return excluded


def load_segments(conn: psycopg.Connection, run_id: int, company_id: int,
                  observations: list[SegmentObservation]) -> int:
    """Returns the number of rows written (0 when nothing changed)."""
    if not observations:
        return 0
    with conn.cursor() as cur:
        cur.executemany(UPSERT_SEGMENTS, [
            {"company_id": company_id, "run_id": run_id, "segment_id": o.segment_id, "metric": o.metric_code, "period_type": o.period.period_type,
             "start": o.period.start_date, "end": o.period.end_date, "accession": o.accession_number,
             "value": o.value, "unit": o.unit, "xbrl_tag": o.xbrl_tag, "dimension_key": o.dimension_key}
            for o in observations])
        written = cur.rowcount
    stored = conn.execute("SELECT count(*) FROM segment_observations WHERE company_id = %s", (company_id,)).fetchone()[0]
    if stored < len(observations):
        raise LoadError(f"prepared {len(observations)} segment values but only {stored} are stored")
    return written


def record_issues(conn, run_id: int, company_id: int, issues: list[Issue]) -> None:
    with conn.cursor() as cur:
        cur.executemany(
            "INSERT INTO data_quality_issues (run_id, company_id, severity, rule_code, details) VALUES (%s,%s,%s,%s,%s)",
            [(run_id, company_id, i.severity, i.rule_code, i.details) for i in issues])


def load_company(conn: psycopg.Connection, run_id: int, company_id: int,
                 filings: list[dict], observations: list[Observation]) -> dict[str, int]:
    """Caller owns the transaction, so any exception leaves the database untouched."""
    used = {o.accession_number for o in observations}
    with conn.cursor() as cur:
        cur.executemany("""
            INSERT INTO filings (company_id, accession_number, form_type, filed_date, report_date, document_url)
            VALUES (%(company_id)s, %(accession_number)s, %(form_type)s, %(filed_date)s, %(report_date)s, %(document_url)s)
            ON CONFLICT (accession_number) DO NOTHING""",
            [{**f, "company_id": company_id} for f in filings if f["accession_number"] in used])
        cur.execute(STAGE)
        with cur.copy("COPY stage FROM STDIN") as copy:
            for o in observations:
                p = o.period
                copy.write_row((o.metric_code, p.period_type, p.start_date, p.end_date, p.fiscal_year,
                                p.fiscal_quarter, o.accession_number, o.value, o.unit, o.xbrl_tag))
        params = {"company_id": company_id, "run_id": run_id}
        cur.execute(UPSERT_PERIODS, params)
        inserted, updated = cur.execute(UPSERT_FACTS, params).fetchone()
        stored = cur.execute("""
            SELECT count(*) FROM stage s
            JOIN financial_metrics m USING (metric_code)
            JOIN filings f USING (accession_number)
            JOIN financial_observations o ON o.metric_id = m.metric_id AND o.filing_id = f.filing_id
            JOIN reporting_periods p ON p.period_id = o.period_id AND p.period_type = s.period_type
                                    AND p.end_date = s.end_date AND p.start_date IS NOT DISTINCT FROM s.start_date
            WHERE o.value = s.value""").fetchone()[0]
        cur.execute("DROP TABLE stage")
    if stored != len(observations):
        raise LoadError(f"staged {len(observations)} observations but only {stored} are stored")
    return {"inserted": inserted, "updated": updated, "unchanged": len(observations) - inserted - updated}


def reconcile(conn, run_id: int, company_id: int, sql_path: Path) -> int:
    """Run the SQL reconciliation rules; return how many errors they raised."""
    conn.execute(sql_path.read_text(), {"run_id": run_id, "company_id": company_id})
    return conn.execute("""SELECT count(*) FROM data_quality_issues
                           WHERE run_id = %s AND company_id = %s AND severity = 'error'""",
                        (run_id, company_id)).fetchone()[0]
