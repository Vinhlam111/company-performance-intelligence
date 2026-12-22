-- title: Peer ranking on calendar-aligned figures
-- question: Who leads on growth and profitability, comparing the same months?
-- techniques: RANK, DENSE_RANK, trailing-12-month windows, subquery
-- purpose: Fiscal 2025 covers different months at each company. This ranks trailing
--          12-month figures for the latest calendar quarter that every company has reported.
SELECT ticker, calendar_year, calendar_quarter, end_date AS quarter_end,
       round(ttm_revenue / 1e9, 1) AS ttm_revenue_bn, revenue_rank,
       ttm_revenue_growth AS growth_pct,             growth_rank,
       ttm_operating_margin AS operating_margin_pct, operating_margin_rank,
       ttm_fcf_margin AS fcf_margin_pct,             fcf_margin_rank
FROM v_peer_ranking
WHERE (calendar_year, calendar_quarter) = (
        SELECT calendar_year, calendar_quarter
        FROM v_peer_ranking
        GROUP BY calendar_year, calendar_quarter
        HAVING count(*) = (SELECT count(*) FROM companies WHERE is_active)
        ORDER BY 1 DESC, 2 DESC
        LIMIT 1)
ORDER BY growth_rank;
