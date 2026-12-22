-- title: Quarterly momentum with seasonality removed
-- question: Is the latest quarter really better, or is it just the season?
-- techniques: LAG(1), LAG(4), rolling average window frame, CASE WHEN
-- purpose: Quarter-over-quarter growth is distorted by holiday quarters. Setting it
--          beside year-over-year growth and a 4-quarter average separates the two.
SELECT ticker, fiscal_year, fiscal_quarter,
       round(revenue / 1e9, 2)                AS revenue_bn,
       revenue_growth_qoq                     AS qoq_pct,
       revenue_growth                         AS yoy_pct,
       round(revenue_rolling_avg_4q / 1e9, 2) AS rolling_avg_4q_bn,
       CASE WHEN revenue_growth_qoq IS NULL OR revenue_growth IS NULL THEN 'not enough history'
            WHEN revenue_growth_qoq > 0 AND revenue_growth > 0 THEN 'growing on both measures'
            WHEN revenue_growth_qoq < 0 AND revenue_growth > 0 THEN 'seasonal dip, still up on the year'
            WHEN revenue_growth_qoq > 0 AND revenue_growth < 0 THEN 'seasonal lift, down on the year'
            ELSE 'down or flat' END           AS reading
FROM v_quarterly_performance
ORDER BY ticker, fiscal_year DESC, fiscal_quarter DESC;
