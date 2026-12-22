"""TRANSFORM: turn raw XBRL facts into standardised observations.

Pure functions: no network, no database. Three traps in the SEC data shape this:

1. `fy`/`fp` on a fact describe the FILING, not the fact. A FY2024 10-K labels its
   2022 comparative column fy=2024. Fiscal periods are therefore computed from dates.
2. One filing mixes 3-month, year-to-date, annual and even trailing-12-month values
   for the same tag. Period type is decided by duration AND fiscal position.
3. Filers change tags over time, so each metric has a prioritised list of tags.
"""
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import date, timedelta
from decimal import Decimal

FORMS = {"10-K", "10-K/A", "10-Q", "10-Q/A"}


@dataclass(frozen=True)
class Period:
    period_type: str            # quarter | ytd | annual | instant
    start_date: date | None
    end_date: date
    fiscal_year: int
    fiscal_quarter: int

    @property
    def slot(self) -> tuple:
        return self.period_type, self.fiscal_year, self.fiscal_quarter


@dataclass(frozen=True)
class TagRule:
    metric_code: str
    taxonomy: str
    xbrl_tag: str
    rank: int                   # lower wins; company-specific rules sort first
    unit: str
    basis: str                  # duration | instant


@dataclass(frozen=True)
class Observation:
    metric_code: str
    period: Period
    accession_number: str
    value: Decimal
    unit: str
    xbrl_tag: str


@dataclass(frozen=True)
class Issue:
    severity: str               # info | warning | error
    rule_code: str
    details: str


@dataclass
class TransformResult:
    observations: list[Observation] = field(default_factory=list)
    issues: list[Issue] = field(default_factory=list)


def fiscal_position(end: date, fye_month: int) -> tuple[int, int]:
    """(fiscal_year, fiscal_quarter) for a period ending on `end`.

    The fiscal year is named for the calendar year it ends in. Stepping back one week
    absorbs 52/53-week calendars, whose periods can spill a few days into a new month.
    """
    anchor = end - timedelta(days=7)
    year = anchor.year if anchor.month <= fye_month else anchor.year + 1
    return year, ((anchor.month - fye_month - 1) % 12) // 3 + 1


def classify_period(start: date | None, end: date, fye_month: int) -> Period | None:
    """Return the fiscal period, or None if the dates fit no standard period."""
    # Month position inside the fiscal quarter: only quarter-end dates qualify.
    if ((end - timedelta(days=7)).month - fye_month) % 3 != 0:
        return None
    year, quarter = fiscal_position(end, fye_month)
    if start is None:
        return Period("instant", None, end, year, quarter)
    days = (end - start).days + 1
    if 80 <= days <= 100:
        return Period("quarter", start, end, year, quarter)
    if quarter in (2, 3) and abs(days - 91 * quarter) <= 12:
        return Period("ytd", start, end, year, quarter)
    if quarter == 4 and 357 <= days <= 378:     # a 12-month span at Q1-Q3 is TTM: rejected
        return Period("annual", start, end, year, quarter)
    return None


def _entries(facts: dict, rule: TagRule):
    return facts.get("facts", {}).get(rule.taxonomy, {}).get(rule.xbrl_tag, {}).get("units", {})


def transform(facts: dict, rules: list[TagRule], fye_month: int, start_year: int,
              known_filings: set[str]) -> TransformResult:
    result = TransformResult()
    # (metric, period, accession) -> {rank: (value, tag)}
    candidates: dict[tuple, dict[int, tuple[Decimal, TagRule]]] = defaultdict(dict)
    skipped: Counter = Counter()

    for rule in rules:
        units = _entries(facts, rule)
        for other, entries in units.items():
            if other == rule.unit or not any(
                    fiscal_position(date.fromisoformat(e["end"]), fye_month)[0] >= start_year for e in entries):
                continue
            result.issues.append(Issue("warning", "unexpected_unit",
                                       f"{rule.xbrl_tag}: ignored values in {other}, expected {rule.unit}"))
        for raw in units.get(rule.unit, []):
            if raw.get("form") not in FORMS:
                continue
            if raw.get("val") is None:
                skipped["null_value"] += 1
                continue
            start = date.fromisoformat(raw["start"]) if raw.get("start") else None
            end = date.fromisoformat(raw["end"])
            if fiscal_position(end, fye_month)[0] < start_year:
                continue
            if (start is None) != (rule.basis == "instant"):
                skipped["wrong_basis"] += 1
                continue
            period = classify_period(start, end, fye_month)
            if period is None:
                skipped["non_standard_period"] += 1
                continue
            if raw["accn"] not in known_filings:
                skipped["filing_not_indexed"] += 1
                continue
            value = Decimal(str(raw["val"]))
            slot = candidates[(rule.metric_code, period, raw["accn"])]
            if rule.rank in slot and slot[rule.rank][0] != value:
                result.issues.append(Issue(
                    "error", "conflicting_duplicate",
                    f"{rule.xbrl_tag} {period.slot} in {raw['accn']}: {slot[rule.rank][0]} vs {value}"))
                continue
            slot[rule.rank] = (value, rule)

    for reason, count in sorted(skipped.items()):
        result.issues.append(Issue("info", reason, f"{count} raw facts not loaded"))

    canonical, date_issues = _canonical_periods({period for _, period, _ in candidates}, candidates)
    result.issues += date_issues
    for (metric, period, accn), ranked in candidates.items():
        if canonical[period.slot] != period:
            continue
        value, rule = ranked[min(ranked)]
        result.observations.append(Observation(metric, period, accn, value, rule.unit, rule.xbrl_tag))
    return result


def _canonical_periods(periods: set[Period], candidates) -> tuple[dict, list[Issue]]:
    """One set of dates per fiscal slot. Filers occasionally mistype a context date;
    the dates used by most facts win, and the outliers are reported, not blended in."""
    votes = Counter(period for _, period, _ in candidates)
    by_slot = defaultdict(list)
    for period in periods:
        by_slot[period.slot].append(period)
    canonical, issues = {}, []
    for slot, options in by_slot.items():
        options.sort(key=lambda p: (-votes[p], p.end_date, p.start_date or p.end_date))
        canonical[slot] = options[0]
        for odd in options[1:]:
            issues.append(Issue("warning", "off_calendar_dates",
                                f"{slot}: {votes[odd]} facts dated {odd.start_date}..{odd.end_date} not loaded; "
                                f"using {options[0].start_date}..{options[0].end_date}"))
    return canonical, issues
