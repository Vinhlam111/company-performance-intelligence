"""Segment, product and region figures from the XBRL instance inside each 10-K.

Pure functions. The catalogue in the database decides which dimensional facts are wanted;
everything else in the file (subtotals, related parties, hedges, ...) is ignored.
"""
import xml.etree.ElementTree as ET
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from .transform import Issue, Period, TagRule, classify_period

XBRLI = "{http://www.xbrl.org/2003/instance}"
MEMBER = "{http://xbrl.org/2006/xbrldi}explicitMember"
TYPED = "{http://xbrl.org/2006/xbrldi}typedMember"
AXES = {"StatementBusinessSegmentsAxis": "segment", "ProductOrServiceAxis": "product",
        "StatementGeographicalAxis": "region"}
METRICS = {"revenue", "operating_income", "gross_profit"}


@dataclass(frozen=True)
class DimensionalFact:
    tag: str
    key: str                    # e.g. "product=IPhoneMember"
    start: date
    end: date
    value: Decimal
    decimals: float             # XBRL precision: -6 = millions. Higher is more precise.


@dataclass(frozen=True)
class SegmentObservation:
    segment_id: int
    metric_code: str
    period: Period
    accession_number: str
    value: Decimal
    unit: str
    xbrl_tag: str
    dimension_key: str


def _local(name: str) -> str:
    return name.rsplit("}", 1)[-1].rsplit(":", 1)[-1]


def dimension_key(members: list[tuple[str, str]]) -> str | None:
    """Prefix-free key, or None if the fact has a dimension outside the three axes.

    "Operating segments" on the consolidation axis is only a qualifier that some filers
    add to every segment figure, so it is dropped."""
    parts = []
    for axis, member in members:
        axis, member = _local(axis), _local(member)
        if axis == "ConsolidationItemsAxis" and member == "OperatingSegmentsMember":
            continue
        if axis not in AXES:
            return None
        parts.append(f"{AXES[axis]}={member}")
    return "|".join(sorted(parts)) or None


def parse_instance(xml: bytes, tags: set[str]) -> Iterator[DimensionalFact]:
    root = ET.fromstring(xml)
    contexts = {}
    for ctx in root.iter(f"{XBRLI}context"):
        start, end = ctx.find(f".//{XBRLI}startDate"), ctx.find(f".//{XBRLI}endDate")
        if start is None or next(ctx.iter(TYPED), None) is not None:
            continue
        key = dimension_key([(m.get("dimension"), m.text.strip()) for m in ctx.iter(MEMBER)])
        if key:
            contexts[ctx.get("id")] = key, date.fromisoformat(start.text.strip()[:10]), date.fromisoformat(end.text.strip()[:10])
    usd = {u.get("id") for u in root.iter(f"{XBRLI}unit")
           if [_local(m.text.strip()) for m in u.iter(f"{XBRLI}measure")] == ["USD"]}
    for fact in root:
        tag, ctx = _local(fact.tag), contexts.get(fact.get("contextRef"))
        if tag in tags and ctx and fact.get("unitRef") in usd and fact.text and fact.text.strip():
            decimals = fact.get("decimals", "INF")
            yield DimensionalFact(tag, *ctx, Decimal(fact.text.strip()),
                                  float("inf") if decimals == "INF" else float(decimals))


def transform_segments(facts: Iterator[DimensionalFact], rules: list[TagRule], mapping: dict[str, list[tuple[int, str]]],
                       fye_month: int, start_year: int, accession: str
                       ) -> tuple[list[SegmentObservation], list[Issue]]:
    """`mapping` is dimension_key -> [(segment id, segment type)]; one key may serve two breakdowns.

    Profit is kept for business segments only: companies do not report it for the others, so a
    segment that doubles as a product line would otherwise look like the only profitable product."""
    by_tag = {r.xbrl_tag: r for r in rules if r.metric_code in METRICS}
    best: dict[tuple, tuple] = {}
    issues = []
    for fact in facts:
        rule = by_tag.get(fact.tag)
        if rule is None or fact.key not in mapping:
            continue
        period = classify_period(fact.start, fact.end, fye_month)
        if period is None or period.period_type != "annual" or period.fiscal_year < start_year:
            continue
        for segment_id, segment_type in mapping[fact.key]:
            if rule.metric_code != "revenue" and segment_type != "business":
                continue
            slot = segment_id, rule.metric_code, period
            order = rule.rank, -fact.decimals           # preferred tag, then the most precise statement of it
            held = best.get(slot)
            if held and held[0] == order and held[1].value != fact.value:
                issues.append(Issue("error", "conflicting_duplicate",
                                    f"{fact.key} {rule.metric_code} FY{period.fiscal_year} in {accession}: "
                                    f"{held[1].value} vs {fact.value}"))
            if held is None or order < held[0]:
                best[slot] = order, fact
    return [SegmentObservation(seg, metric, period, accession, f.value, "USD", f.tag, f.key)
            for (seg, metric, period), (_, f) in best.items()], issues
