"""VALIDATE: record-level checks that run before anything touches the database.

Cross-statement reconciliation (A = L + E, quarters = year, ...) is done in SQL after
loading, inside the same transaction: see sql/quality/reconciliation.sql.
"""
from .transform import Issue, Observation

NON_NEGATIVE = {"revenue", "cost_of_revenue", "total_assets", "total_liabilities",
                "cash_and_equivalents", "capital_expenditures"}


def validate(observations: list[Observation], required: dict[str, str]) -> list[Issue]:
    """`required` maps metric_code -> 'duration' | 'instant'."""
    issues: list[Issue] = []
    if not observations:
        return [Issue("error", "no_data", "no usable observations were extracted")]

    seen: set[tuple] = set()
    present: dict[tuple[int, int], set[str]] = {}
    for obs in observations:
        key = (obs.metric_code, obs.period, obs.accession_number)
        if key in seen:
            issues.append(Issue("error", "duplicate", f"{key} appears twice"))
        seen.add(key)
        if obs.metric_code in NON_NEGATIVE and obs.value < 0:
            issues.append(Issue("error", "negative_value",
                                f"{obs.metric_code} {obs.period.slot} = {obs.value} in {obs.accession_number}"))
        if obs.unit == "USD/shares" and abs(obs.value) > 1000:
            issues.append(Issue("error", "implausible_eps", f"{obs.period.slot} = {obs.value}"))
        if obs.period.period_type == "annual" or (
                obs.period.period_type == "instant" and obs.period.fiscal_quarter == 4):
            present.setdefault((obs.period.fiscal_year, 4), set()).add(obs.metric_code)

    # Missing annual metrics are reported by name. They are never filled in.
    years = {o.period.fiscal_year for o in observations if o.period.period_type == "annual"}
    for year in sorted(years):
        for metric in sorted(set(required) - present.get((year, 4), set())):
            issues.append(Issue("warning", "missing_metric", f"FY{year}: {metric} not found under any mapped tag"))
    for year in range(min(years, default=0), max(years, default=-1) + 1):
        if year not in years:
            issues.append(Issue("error", "missing_year", f"no annual data for FY{year}"))
    return issues
