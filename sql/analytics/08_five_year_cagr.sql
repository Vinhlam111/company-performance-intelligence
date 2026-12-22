-- title: Compound growth over the last five years
-- question: Setting single good years aside, who has grown fastest?
-- techniques: FIRST_VALUE, LAST_VALUE, ROW_NUMBER, CTE
-- purpose: Compares the start and end of a five-year span. Where net income grows
--          faster than revenue, the company became more profitable as it grew.
WITH numbered AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY ticker ORDER BY fiscal_year DESC) AS years_back
    FROM v_annual_financials
), span AS (
    SELECT DISTINCT ticker,
           FIRST_VALUE(fiscal_year) OVER w AS from_year, LAST_VALUE(fiscal_year) OVER w AS to_year,
           FIRST_VALUE(revenue)     OVER w AS rev_start, LAST_VALUE(revenue)     OVER w AS rev_end,
           FIRST_VALUE(net_income)  OVER w AS ni_start,  LAST_VALUE(net_income)  OVER w AS ni_end
    FROM numbered
    WHERE years_back <= 6                    -- six year-ends enclose five years of growth
    WINDOW w AS (PARTITION BY ticker ORDER BY fiscal_year
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT ticker, from_year, to_year,
       round((power(rev_end / rev_start, 1.0 / (to_year - from_year)) - 1) * 100, 1) AS revenue_cagr_pct,
       CASE WHEN ni_start > 0 AND ni_end > 0
            THEN round((power(ni_end / ni_start, 1.0 / (to_year - from_year)) - 1) * 100, 1)
       END AS net_income_cagr_pct
FROM span
WHERE to_year > from_year
ORDER BY revenue_cagr_pct DESC;
