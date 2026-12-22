from datetime import date
from decimal import Decimal

import pytest
from bi_etl.transform import TagRule, classify_period, fiscal_position, transform

D = date.fromisoformat


@pytest.mark.parametrize("end, fye, expected", [
    ("2024-09-28", 9, (2024, 4)),   # Apple FY2024, last Saturday of September
    ("2023-04-01", 9, (2023, 2)),   # Apple Q2 FY2023 spills one day into April
    ("2022-12-31", 9, (2023, 1)),
    ("2025-01-31", 1, (2025, 4)),   # Walmart fiscal 2025
    ("2024-04-30", 1, (2025, 1)),
    ("2025-01-26", 1, (2025, 4)),   # NVIDIA, last Sunday of January
    ("2024-06-30", 6, (2024, 4)),   # Microsoft
    ("2024-12-31", 12, (2024, 4)),
])
def test_fiscal_position(end, fye, expected):
    assert fiscal_position(D(end), fye) == expected


@pytest.mark.parametrize("start, end, fye, expected", [
    ("2024-06-30", "2024-09-28", 9, "quarter"),     # 13 weeks
    ("2022-09-25", "2022-12-31", 9, "quarter"),     # 14 weeks
    ("2023-10-01", "2024-03-30", 9, "ytd"),
    ("2023-10-01", "2024-06-29", 9, "ytd"),
    ("2022-09-25", "2023-09-30", 9, "annual"),      # 53 weeks
    (None, "2024-09-28", 9, "instant"),
    ("2023-07-01", "2024-06-30", 12, None),         # trailing 12 months at Q2 is NOT an annual figure
    ("2024-06-01", "2024-06-30", 12, None),         # single month
    ("2024-02-01", "2024-04-30", 12, None),         # three months, but not a fiscal quarter
    ("2024-04-01", "2024-12-31", 12, None),         # nine months ending at year-end is not YTD
])
def test_classify_period(start, end, fye, expected):
    period = classify_period(D(start) if start else None, D(end), fye)
    assert (period.period_type if period else None) == expected


def fact(val, accn="A", start="2024-01-01", end="2024-03-31", form="10-Q"):
    return {"start": start, "end": end, "val": val, "accn": accn, "fy": 1999, "fp": "FY", "form": form}


def rule(tag, rank=1):
    return TagRule("revenue", "us-gaap", tag, rank, "USD", "duration")


def run(tags, rules, known=("A", "B")):
    return transform({"facts": {"us-gaap": {t: {"units": u} for t, u in tags.items()}}}, rules, 12, 2020, set(known))


def test_fiscal_year_comes_from_dates_not_from_the_filing_label():
    assert run({"R": {"USD": [fact(5)]}}, [rule("R")]).observations[0].period.fiscal_year == 2024


def test_tag_priority_and_fallback():
    tags = {"Best": {"USD": [fact(5, "A")]}, "Second": {"USD": [fact(4, "A"), fact(3, "B")]}}
    got = {o.accession_number: (o.value, o.xbrl_tag)
           for o in run(tags, [rule("Best"), rule("Second", 2)]).observations}
    assert got == {"A": (Decimal(5), "Best"), "B": (Decimal(3), "Second")}


def test_missing_value_is_skipped_and_reported_never_zeroed():
    result = run({"R": {"USD": [fact(None)]}}, [rule("R")])
    assert result.observations == []
    assert [i.rule_code for i in result.issues] == ["null_value"]


def test_reported_zero_is_kept():
    assert run({"R": {"USD": [fact(0)]}}, [rule("R")]).observations[0].value == 0


def test_exact_duplicates_collapse_and_conflicts_are_errors():
    same = run({"R": {"USD": [fact(5), fact(5)]}}, [rule("R")])
    assert len(same.observations) == 1 and not same.issues
    clash = run({"R": {"USD": [fact(5), fact(6)]}}, [rule("R")])
    assert [(i.severity, i.rule_code) for i in clash.issues] == [("error", "conflicting_duplicate")]


def test_wrong_unit_other_forms_and_unknown_filings_are_not_loaded():
    result = run({"R": {"EUR": [fact(5)], "USD": [fact(5, form="8-K"), fact(5, accn="Z")]}}, [rule("R")])
    assert result.observations == []
    assert {i.rule_code for i in result.issues} == {"unexpected_unit", "filing_not_indexed"}


def test_mistyped_dates_are_reported_not_mixed_in():
    result = run({"R": {"USD": [fact(5, "A"), fact(5, "B"), fact(5, "C", start="2024-01-02")]}},
                 [rule("R")], known="ABC")
    assert {o.accession_number for o in result.observations} == {"A", "B"}
    assert [i.rule_code for i in result.issues] == ["off_calendar_dates"]
