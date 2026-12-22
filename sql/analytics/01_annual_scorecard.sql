-- title: Latest annual scorecard
-- question: How did each company do in its most recent full fiscal year?
-- techniques: DISTINCT ON, INNER JOIN, LEFT JOIN, view reuse
-- purpose: The one-page summary an executive asks for first. Industry is joined in
--          because a 4% margin means something different in retail and in software.
SELECT DISTINCT ON (c.ticker)
       c.ticker, i.industry_name, p.fiscal_year, p.end_date AS fiscal_year_end,
       round(p.revenue / 1e9, 1)    AS revenue_bn,
       p.revenue_growth             AS revenue_growth_pct,
       p.gross_margin               AS gross_margin_pct,
       p.operating_margin           AS operating_margin_pct,
       p.net_margin                 AS net_margin_pct,
       round(p.free_cash_flow / 1e9, 1) AS free_cash_flow_bn
FROM companies c
INNER JOIN v_annual_performance p ON p.company_id = c.company_id
LEFT  JOIN company_industries ci  ON ci.company_id = c.company_id AND ci.is_primary
LEFT  JOIN industries i           ON i.industry_id = ci.industry_id
ORDER BY c.ticker, p.fiscal_year DESC;
