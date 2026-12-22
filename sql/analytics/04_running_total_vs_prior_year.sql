-- title: Year-to-date revenue against last year's pace
-- question: Part-way through the year, is the company ahead of last year?
-- techniques: Running total (SUM OVER), self LEFT JOIN
-- purpose: A running total is built from standalone quarters, so nothing is counted twice.
WITH ytd AS (
    SELECT ticker, fiscal_year, fiscal_quarter,
           SUM(revenue) OVER (PARTITION BY ticker, fiscal_year ORDER BY fiscal_quarter
                              ROWS UNBOUNDED PRECEDING) AS revenue_ytd
    FROM v_quarterly_financials
)
SELECT cur.ticker, cur.fiscal_year, cur.fiscal_quarter,
       round(cur.revenue_ytd / 1e9, 1)  AS revenue_ytd_bn,
       round(prev.revenue_ytd / 1e9, 1) AS prior_year_ytd_bn,
       pct_change(cur.revenue_ytd, prev.revenue_ytd) AS ahead_of_last_year_pct
FROM ytd cur
LEFT JOIN ytd prev ON prev.ticker = cur.ticker
                  AND prev.fiscal_year = cur.fiscal_year - 1
                  AND prev.fiscal_quarter = cur.fiscal_quarter
ORDER BY cur.ticker, cur.fiscal_year DESC, cur.fiscal_quarter DESC;
