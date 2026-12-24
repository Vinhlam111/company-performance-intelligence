-- title: Segment momentum
-- question: Which segments are speeding up or slowing down right now?
-- techniques: LAG with gap check, ROW_NUMBER for latest, ARRAY_AGG of recent quarters, CASE
-- purpose: Compares each segment's latest year-over-year growth with the quarter before. Growth is
--          against the same quarter last year, so seasonality does not count as momentum.
WITH steps AS (
    SELECT ticker, segment_name, fiscal_year, fiscal_quarter, revenue, revenue_growth, segment_margin,
           LAG(revenue_growth) OVER w AS previous_growth,
           fiscal_year * 4 + fiscal_quarter - LAG(fiscal_year * 4 + fiscal_quarter) OVER w AS gap,
           ROW_NUMBER() OVER (PARTITION BY ticker, segment_name ORDER BY fiscal_year DESC, fiscal_quarter DESC) AS recency,
           max(fiscal_year * 4 + fiscal_quarter) OVER (PARTITION BY ticker) = fiscal_year * 4 + fiscal_quarter  AS is_current
    FROM v_quarterly_segment_performance
    WHERE segment_type = 'business'
    WINDOW w AS (PARTITION BY ticker, segment_name ORDER BY fiscal_year, fiscal_quarter)
), recent AS (
    SELECT ticker, segment_name,
           array_to_string(array_agg(COALESCE(round(revenue_growth, 1)::text, 'n/a') ORDER BY recency DESC), ' > ') AS last_four_growth_pct
    FROM steps WHERE recency <= 4 GROUP BY ticker, segment_name
)
SELECT s.ticker, s.segment_name, 'FY' || s.fiscal_year || ' Q' || s.fiscal_quarter AS quarter,
       s.revenue, s.revenue_growth AS growth_pct, r.last_four_growth_pct,
       CASE WHEN gap = 1 THEN s.revenue_growth - s.previous_growth END AS change_pp,
       CASE WHEN gap = 1 AND s.revenue_growth - s.previous_growth >=  2 THEN 'speeding up'
            WHEN gap = 1 AND s.revenue_growth - s.previous_growth <= -2 THEN 'slowing down'
            WHEN gap = 1 AND s.previous_growth IS NOT NULL AND s.revenue_growth IS NOT NULL THEN 'steady' END AS direction,
       s.segment_margin
FROM steps s INNER JOIN recent r USING (ticker, segment_name)
WHERE s.is_current
ORDER BY change_pp DESC NULLS LAST;
