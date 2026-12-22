-- title: What moved the operating margin?
-- question: Did margin change because of pricing and product cost, or because of overheads?
-- techniques: CTE, LAG, CASE WHEN, additive decomposition
-- purpose: Operating margin = gross margin - operating expense ratio, so its change splits
--          exactly into those two parts. This says where to look, not why it happened.
WITH ratios AS (
    SELECT ticker, fiscal_year, gross_margin, opex_ratio, operating_margin,
           gross_margin - LAG(gross_margin) OVER w         AS from_gross_margin,
           -(opex_ratio - LAG(opex_ratio) OVER w)          AS from_operating_expenses,
           operating_margin - LAG(operating_margin) OVER w AS total_change
    FROM v_annual_performance
    WINDOW w AS (PARTITION BY ticker ORDER BY fiscal_year)
)
SELECT ticker, fiscal_year, operating_margin AS operating_margin_pct,
       total_change AS total_change_pp, from_gross_margin AS from_gross_margin_pp,
       from_operating_expenses AS from_opex_pp,
       CASE WHEN abs(total_change) < 0.5 THEN 'broadly stable'
            WHEN abs(from_gross_margin) >= abs(from_operating_expenses) THEN 'mainly gross margin'
            ELSE 'mainly operating expenses' END AS main_driver
FROM ratios
WHERE total_change IS NOT NULL
ORDER BY ticker, fiscal_year;
