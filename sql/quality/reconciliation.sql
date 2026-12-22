-- =============================================================================
-- Post-load reconciliation. Runs inside the load transaction for one company:
-- any 'error' rolls the load back, 'warning' and 'info' are kept for the UI.
-- =============================================================================
INSERT INTO data_quality_issues (run_id, company_id, severity, rule_code, details)
WITH annual AS (
    SELECT * FROM v_annual_financials WHERE company_id = %(company_id)s
), quarterly AS (
    SELECT * FROM v_quarterly_facts WHERE company_id = %(company_id)s
), facts AS (
    SELECT * FROM v_current_facts WHERE company_id = %(company_id)s
), findings AS (
    -- Rule 1: assets = liabilities + equity + temporary equity, where liabilities are REPORTED
    SELECT 'error' AS severity, 'balance_sheet_identity' AS rule_code,
           format('%%s: assets %%s <> liabilities %%s + equity %%s', a.end_date, a.value, l.value, e.value) AS details
    FROM facts a
    INNER JOIN facts l ON l.period_id = a.period_id AND l.metric_code = 'total_liabilities'
    INNER JOIN facts e ON e.period_id = a.period_id AND e.metric_code = 'total_equity'
    LEFT  JOIN facts n ON n.period_id = a.period_id AND n.metric_code = 'redeemable_nci'
    LEFT  JOIN facts t ON t.period_id = a.period_id AND t.metric_code = 'other_temporary_equity'
    WHERE a.metric_code = 'total_assets'
      AND abs(a.value - l.value - e.value - COALESCE(n.value, 0) - COALESCE(t.value, 0)) > 0.001 * a.value

    UNION ALL
    -- Rule 2: reported gross profit = revenue - cost of revenue
    SELECT 'error', 'gross_profit_identity',
           format('FY%%s: reported %%s, computed %%s', fiscal_year, gross_profit, revenue - cost_of_revenue)
    FROM annual
    WHERE NOT gross_profit_is_calculated AND abs(gross_profit - (revenue - cost_of_revenue)) > 0.001 * revenue

    UNION ALL
    -- Rule 3: gross profit - operating expenses = operating income
    SELECT 'error', 'operating_income_identity',
           format('FY%%s: %%s - %%s <> %%s', fiscal_year, gross_profit, operating_expenses, operating_income)
    FROM annual
    WHERE NOT operating_expenses_is_calculated
      AND abs(gross_profit - operating_expenses - operating_income) > 0.001 * revenue

    UNION ALL
    -- Rule 4: a derived quarter of a always-positive metric must be positive. Catches a
    -- restated full year being differenced against un-restated nine-month figures.
    SELECT 'error', 'implausible_derived_quarter',
           format('FY%%s Q%%s %%s = %%s', fiscal_year, fiscal_quarter, metric_code, value)
    FROM quarterly WHERE is_derived AND metric_code IN ('revenue', 'cost_of_revenue') AND value <= 0

    UNION ALL
    -- Rule 5: four quarters exist and add up to the reported year (no double counting)
    SELECT CASE WHEN count(q.value) = 4 THEN 'warning' ELSE 'info' END, 'quarters_vs_year',
           format('FY%%s %%s: %%s quarters sum to %%s, year is %%s', f.fiscal_year, f.metric_code,
                  count(q.value), COALESCE(sum(q.value)::text, 'n/a'), f.value)
    FROM facts f
    LEFT JOIN quarterly q ON q.metric_code = f.metric_code AND q.fiscal_year = f.fiscal_year
    WHERE f.period_type = 'annual' AND f.is_additive
    GROUP BY f.fiscal_year, f.metric_code, f.value
    HAVING count(q.value) < 4 OR abs(sum(q.value) - f.value) > 0.001 * abs(f.value)

    UNION ALL
    -- Rule 6: the same metric and period was later refiled with a different number
    SELECT 'info', 'restated_value',
           format('%%s %%s ending %%s: %%s later filed as %%s', m.metric_code, p.period_type, p.end_date,
                  min(o.value), max(o.value))
    FROM financial_observations o
    INNER JOIN reporting_periods p USING (period_id)
    INNER JOIN financial_metrics m USING (metric_id)
    WHERE o.company_id = %(company_id)s AND m.unit = 'USD'
    GROUP BY m.metric_code, p.period_type, p.end_date
    HAVING count(DISTINCT o.value) > 1

    UNION ALL
    -- Rule 7: every year with a breakdown has at least one filing whose parts add up to revenue
    SELECT 'warning', 'breakdown_incomplete',
           format('FY%%s %%s: parts sum to %%s, revenue is %%s', fiscal_year, segment_type, round(max(parts_revenue)), round(max(total_revenue)))
    FROM v_segment_reconciliation WHERE company_id = %(company_id)s
    GROUP BY fiscal_year, segment_type
    HAVING NOT bool_or(reconciles)
)
SELECT %(run_id)s, %(company_id)s, severity, rule_code, details FROM findings;
