-- title: Seasonality by fiscal quarter
-- question: How much of the year does each quarter bring in?
-- techniques: Window SUM as a denominator, GROUP BY, HAVING, conditional aggregation
-- purpose: Helps plan inventory, staffing and cash. Only complete years are used, since
--          a part-year would inflate every quarter's share.
--          For fast growers, later quarters are larger through growth as well as season.
WITH shares AS (
    SELECT ticker, fiscal_year, fiscal_quarter,
           revenue / SUM(revenue) OVER (PARTITION BY ticker, fiscal_year) * 100 AS share_pct,
           COUNT(revenue)         OVER (PARTITION BY ticker, fiscal_year)       AS quarters
    FROM v_quarterly_financials
)
SELECT ticker, count(DISTINCT fiscal_year) AS full_years,
       round(avg(share_pct) FILTER (WHERE fiscal_quarter = 1), 1) AS q1_pct,
       round(avg(share_pct) FILTER (WHERE fiscal_quarter = 2), 1) AS q2_pct,
       round(avg(share_pct) FILTER (WHERE fiscal_quarter = 3), 1) AS q3_pct,
       round(avg(share_pct) FILTER (WHERE fiscal_quarter = 4), 1) AS q4_pct,
       round(max(share_pct) - min(share_pct), 1)                  AS widest_gap_pp
FROM shares
WHERE quarters = 4
GROUP BY ticker
HAVING count(DISTINCT fiscal_year) >= 3
ORDER BY widest_gap_pp DESC;
