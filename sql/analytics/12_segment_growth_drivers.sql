-- title: What drove growth
-- question: Which segment, product or region added the most growth, and which held it back?
-- techniques: Conditional aggregation, ROW_NUMBER from both ends, FILTER, reusable view
-- purpose: A fast-growing small part can matter less than a slow-growing large one. Contribution
--          in percentage points weighs both: added together, the parts give company growth.
WITH latest AS (
    SELECT p.*, max(fiscal_year) OVER (PARTITION BY company_id) AS last_year
    FROM v_segment_performance p
), ranked AS (
    SELECT l.*,
           ROW_NUMBER() OVER (PARTITION BY company_id, segment_type ORDER BY growth_contribution DESC) AS from_top,
           ROW_NUMBER() OVER (PARTITION BY company_id, segment_type ORDER BY growth_contribution)      AS from_bottom
    FROM latest l
    WHERE fiscal_year = last_year AND growth_contribution IS NOT NULL
)
SELECT ticker, fiscal_year, segment_type,
       max(company_growth)                                        AS company_growth_pct,
       max(segment_name)        FILTER (WHERE from_top = 1)       AS biggest_driver,
       max(revenue_growth)      FILTER (WHERE from_top = 1)       AS driver_growth_pct,
       max(growth_contribution) FILTER (WHERE from_top = 1)       AS driver_contribution_pp,
       max(segment_name)        FILTER (WHERE from_bottom = 1)    AS weakest_part,
       max(revenue_growth)      FILTER (WHERE from_bottom = 1)    AS weakest_growth_pct,
       max(growth_contribution) FILTER (WHERE from_bottom = 1)    AS weakest_contribution_pp
FROM ranked
GROUP BY ticker, fiscal_year, segment_type
ORDER BY ticker, segment_type;
