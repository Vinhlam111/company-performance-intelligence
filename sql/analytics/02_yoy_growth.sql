-- title: Year-over-year growth, from first principles
-- question: Is growth speeding up or slowing down?
-- techniques: CTE, LAG, NULLIF, named WINDOW
-- purpose: Shows the growth calculation in full rather than through the view.
--          Two LAGs give both growth and the change in growth.
WITH annual AS (
    SELECT ticker, fiscal_year, revenue,
           LAG(revenue) OVER w AS prior_revenue
    FROM v_annual_financials
    WINDOW w AS (PARTITION BY ticker ORDER BY fiscal_year)
), growth AS (
    SELECT *, (revenue - prior_revenue) / NULLIF(prior_revenue, 0) * 100 AS growth_pct
    FROM annual
)
SELECT ticker, fiscal_year,
       round(revenue / 1e9, 1) AS revenue_bn,
       round(growth_pct, 1)    AS growth_pct,
       round(growth_pct - LAG(growth_pct) OVER (PARTITION BY ticker ORDER BY fiscal_year), 1) AS change_in_growth_pp
FROM growth
ORDER BY ticker, fiscal_year;
