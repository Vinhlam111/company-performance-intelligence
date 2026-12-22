-- title: Earnings quality - do profits turn into cash?
-- question: For each dollar of net income, how much operating cash comes in?
-- techniques: GROUP BY, HAVING, aggregates with FILTER
-- purpose: Cash persistently below profit is an early warning sign. HAVING keeps only
--          companies with at least five full years, so an average rests on real history.
--          The ratio means nothing in a loss year, so those are counted separately.
SELECT ticker, count(*) AS years,
       round(sum(operating_cash_flow) / NULLIF(sum(net_income), 0), 2) AS cash_per_dollar_of_profit,
       round(min(operating_cash_flow / net_income) FILTER (WHERE net_income > 0), 2) AS worst_profitable_year,
       round(max(operating_cash_flow / net_income) FILTER (WHERE net_income > 0), 2) AS best_profitable_year,
       count(*) FILTER (WHERE net_income <= 0)                         AS loss_years,
       count(*) FILTER (WHERE operating_cash_flow < net_income)        AS years_cash_below_profit,
       round(sum(free_cash_flow) / 1e9, 1)                             AS cumulative_fcf_bn
FROM v_annual_financials
WHERE operating_cash_flow IS NOT NULL AND net_income IS NOT NULL
GROUP BY ticker
HAVING count(*) >= 5
ORDER BY cash_per_dollar_of_profit DESC;
