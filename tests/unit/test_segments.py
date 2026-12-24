from datetime import date
from decimal import Decimal

from bi_etl.segments import DimensionalFact, dimension_key, parse_instance, transform_segments
from bi_etl.transform import TagRule
from synthetic import instance

SEGMENT = "us-gaap:StatementBusinessSegmentsAxis"


def rule(metric, tag):
    return TagRule(metric, "us-gaap", tag, 1, "USD", "duration")


def fact(value, tag="Revenues", key="segment=A", decimals=-6.0, end=date(2023, 12, 31)):
    return DimensionalFact(tag, key, date(end.year, 1, 1), end, Decimal(value), decimals)


def run(facts, mapping=None, rules=None):
    return transform_segments(iter(facts), rules or [rule("revenue", "Revenues"), rule("operating_income", "OperatingIncomeLoss")],
                              mapping or {"segment=A": [(1, "business")]}, 12, 2020, "acc")


def test_quarterly_filing_yields_quarter_and_year_to_date():
    facts = [f for f in parse_instance(instance(2023, quarter=3).encode(), {"Revenues"}) if f.key == "segment=AlphaMember"]
    found, _ = run(facts, {"segment=AlphaMember": [(1, "business")]})
    assert {(o.period.period_type, o.period.fiscal_year, o.value / 10**6) for o in found} == {
        ("quarter", 2023, 80), ("ytd", 2023, 230), ("quarter", 2022, 70), ("ytd", 2022, 210)}


def test_dimension_key_ignores_prefixes_and_order_but_not_unknown_axes():
    assert dimension_key([("srt:ProductOrServiceAxis", "x:AdsMember"), (SEGMENT, "x:AppsMember")]) == "product=AdsMember|segment=AppsMember"
    assert dimension_key([(SEGMENT, "x:A"), ("srt:ConsolidationItemsAxis", "us-gaap:OperatingSegmentsMember")]) == "segment=A"
    assert dimension_key([(SEGMENT, "x:A"), ("us-gaap:RelatedPartyAxis", "x:P")]) is None      # a slice, not the whole segment
    assert dimension_key([]) is None


def test_parser_reads_values_and_signs():
    facts = {(f.tag, f.key): f.value for f in parse_instance(instance(2021).encode(), {"Revenues", "OperatingIncomeLoss"})}
    assert facts["Revenues", "segment=AlphaMember"] == 300_000_000
    assert facts["OperatingIncomeLoss", "segment=BetaMember"] == -10_000_000


def test_only_catalogued_standard_periods_are_kept():
    trailing_year = DimensionalFact("Revenues", "segment=A", date(2022, 7, 1), date(2023, 6, 30), Decimal(8), -6.0)
    found, issues = run([fact(5), fact(9, key="segment=Subtotal"), fact(7, end=date(2023, 3, 31)), trailing_year, fact(6, end=date(2018, 12, 31))])
    assert {(o.period.period_type, o.value) for o in found} == {("annual", 5), ("quarter", 7)} and not issues


def test_rounded_restatement_is_not_a_conflict_but_a_different_value_is():
    found, issues = run([fact(24_600_000, decimals=-8.0), fact(24_623_000)])
    assert found[0].value == 24_623_000 and not issues
    assert [i.rule_code for i in run([fact(1), fact(2)])[1]] == ["conflicting_duplicate"]


def test_profit_is_kept_for_business_segments_only():
    found, _ = run([fact(5), fact(3, tag="OperatingIncomeLoss")], {"segment=A": [(1, "business"), (2, "product")]})
    assert {(o.segment_id, o.metric_code) for o in found} == {(1, "revenue"), (1, "operating_income"), (2, "revenue")}
