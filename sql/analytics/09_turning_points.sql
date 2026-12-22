-- title: Peaks and troughs in operating margin
-- question: When did profitability turn?
-- techniques: LAG and LEAD together, CASE WHEN
-- purpose: A quarter is a turning point when trailing-12-month margin is above (or below)
--          both neighbours by at least 0.1 percentage points. LEAD looks ahead, so the newest quarter can never qualify.
WITH neighbours AS (
    SELECT ticker, fiscal_year, fiscal_quarter, end_date, ttm_operating_margin AS margin,
           LAG(ttm_operating_margin)  OVER w AS before,
           LEAD(ttm_operating_margin) OVER w AS after
    FROM v_quarterly_performance
    WHERE ttm_operating_margin IS NOT NULL
    WINDOW w AS (PARTITION BY ticker ORDER BY fiscal_year, fiscal_quarter)
)
SELECT ticker, fiscal_year, fiscal_quarter, end_date, margin AS ttm_operating_margin_pct,
       CASE WHEN margin > before THEN 'peak' ELSE 'trough' END AS turning_point
FROM neighbours
WHERE margin - GREATEST(before, after) >= 0.1
   OR LEAST(before, after) - margin >= 0.1
ORDER BY ticker, end_date;
