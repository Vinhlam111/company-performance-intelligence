-- title: Source coverage and traceability
-- question: Where did the numbers come from, and what is missing?
-- techniques: CROSS JOIN with LEFT JOIN anti-gap check, STRING_AGG, HAVING
-- purpose: Builds every company x metric x year combination that SHOULD exist, then looks
--          for it. Gaps are listed here instead of being quietly replaced by zero.
WITH years AS (
    SELECT DISTINCT company_id, ticker, fiscal_year FROM v_annual_financials
), expected AS (
    SELECT y.*, m.metric_code, m.is_required
    FROM years y CROSS JOIN financial_metrics m
)
SELECT e.ticker, e.metric_code,
       count(f.value)                                 AS years_reported,
       count(*)                                       AS years_expected,
       string_agg(DISTINCT f.xbrl_tag, ', ')          AS xbrl_tags_used,
       string_agg('FY' || e.fiscal_year, ', ' ORDER BY e.fiscal_year)
           FILTER (WHERE f.value IS NULL)             AS missing_years,
       max(f.filed_date)                              AS latest_filing
FROM expected e
LEFT JOIN v_current_facts f
       ON f.company_id = e.company_id AND f.metric_code = e.metric_code AND f.fiscal_year = e.fiscal_year
      AND (f.period_type = 'annual' OR (f.period_type = 'instant' AND f.fiscal_quarter = 4))
GROUP BY e.ticker, e.metric_code, e.is_required
HAVING count(f.value) > 0 OR e.is_required
ORDER BY e.ticker, e.metric_code;
