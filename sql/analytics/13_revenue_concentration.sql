-- title: Revenue concentration
-- question: How much does each company depend on its largest product or segment, and is that rising?
-- techniques: SUM of squares (HHI), FIRST_VALUE, LAG over yearly aggregates, DISTINCT ON
-- purpose: The Herfindahl-Hirschman index is the sum of squared shares: 10,000 means one part earns
--          everything. Uses products where a company reports them, otherwise segments. The number
--          depends on how finely a company splits its revenue, so compare it over time first.
WITH chosen_split AS (
    SELECT DISTINCT ON (company_id) company_id, segment_type
    FROM v_segment_performance
    WHERE segment_type IN ('product', 'business')
    ORDER BY company_id, segment_type DESC               -- 'product' sorts after 'business'
), shares AS (
    SELECT p.*, FIRST_VALUE(segment_name) OVER (PARTITION BY p.company_id, p.fiscal_year ORDER BY revenue DESC) AS largest
    FROM v_segment_performance p INNER JOIN chosen_split USING (company_id, segment_type)
), yearly AS (
    SELECT ticker, segment_type, fiscal_year, largest, count(*) AS parts, bool_and(is_comparable) AS is_comparable,
           max(revenue_share) AS largest_share_pct, round(sum(revenue_share ^ 2)) AS hhi
    FROM shares GROUP BY ticker, segment_type, fiscal_year, largest
)
SELECT ticker, fiscal_year, segment_type, parts, largest, largest_share_pct, hhi,
       CASE WHEN is_comparable                            -- blank when the company regrouped its parts
            THEN hhi - LAG(hhi) OVER (PARTITION BY ticker ORDER BY fiscal_year) END AS hhi_change
FROM yearly
ORDER BY ticker, fiscal_year;
