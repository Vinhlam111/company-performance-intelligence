-- =============================================================================
-- 006_quarterly_segments.sql  |  Segment, product and region figures by quarter
--
-- 10-Qs carry the same dimensions as 10-Ks, with three-month and year-to-date columns.
-- No company files a fourth quarter, so Q4 = full year (10-K) - nine months (Q3 10-Q).
-- That is only valid when both filings group the parts the same way. v_segment_values
-- therefore derives Q4 only if:
--   * both filings list exactly the same parts, and
--   * the 10-K did not restate the prior year unless the Q3 10-Q had done so too (otherwise
--     the company regrouped between the two), and
--   * no part comes out negative.
-- Otherwise Q4 stays blank. The rules of 005 then apply to quarters as they do to years.
-- =============================================================================
SET search_path = bi;

CREATE TEMP TABLE quarterly_seg (ticker TEXT, kind TEXT, name TEXT, keys TEXT[]) ON COMMIT DROP;
INSERT INTO quarterly_seg VALUES
 -- other tags for parts that already exist
 ('AMZN','product','Advertising',       '{product=AdvertisingServicesMember}'),
 ('GOOGL','business','Google Services', '{segment=GoogleServicesSegmentMember}'),
 ('GOOGL','business','Google Cloud',    '{segment=GoogleCloudSegmentMember}'),
 ('GOOGL','product','Google Cloud',     '{segment=GoogleCloudSegmentMember}'),
 ('GOOGL','product','Search and other', '{product=GoogleSearchOtherMember|segment=GoogleServicesSegmentMember}'),
 ('GOOGL','product','YouTube ads',      '{product=YouTubeAdvertisingRevenueMember|segment=GoogleServicesSegmentMember}'),
 ('GOOGL','product','Google Network',   '{product=GoogleNetworkMember|segment=GoogleServicesSegmentMember}'),
 ('GOOGL','product','Subscriptions, platforms and devices', '{product=OtherRevenuesMember|segment=GoogleServicesSegmentMember}'),
 ('NVDA','product','Data Center',       '{product=DatacenterMember}'),
 ('NVDA','product','OEM and other',     '{product=OEMIPMember}'),
 ('NVDA','geographic','Other countries','{region=AllOtherCountriesNotSeparatelyDisclosedMember}'),
 -- Tesla prints "Other international" beside China, although the tag reads "non-US"
 ('TSLA','geographic','Other countries','{region=NonUsMember}'),
 ('WMT','business','Walmart U.S.',          '{segment=WalmartUSSegmentMember}'),
 ('WMT','business','Walmart International', '{segment=WalmartInternationalSegmentMember}'),
 ('WMT','business','Sam''s Club U.S.',      '{segment=SamsClubSegmentMember}'),
 -- new groupings, first reported in 10-Qs during 2026
 ('MSFT','business','Agents and Infra',     '{segment=AgentsAndInfraMember}'),
 ('MSFT','business','Devices and Consumer', '{segment=DevicesAndConsumerMember}'),
 ('MSFT','product','Azure',                             '{product=AzureMember}'),
 ('MSFT','product','Microsoft 365 cloud',               '{product=MicrosoftThreeSixFiveCloudMember}'),
 ('MSFT','product','Productivity and server licensing', '{product=ProductivityAndServerLicensingMember}'),
 ('MSFT','product','Search and advertising',            '{product=SearchAndAdvertisingMember}'),   -- wider than "Search and news advertising"
 ('MSFT','product','Industry solutions',                '{product=IndustrySolutionsMember}'),
 ('MSFT','product','Windows OEM and devices',           '{product=WindowsOEMAndDevicesMember}'),
 ('MSFT','product','Frontier and support services',     '{product=FrontierAndSupportServicesMember}'),
 ('NVDA','product','Edge Computing',                    '{product=EdgeComputingMember}');          -- Data Center continues beside it

INSERT INTO company_segments (company_id, segment_name, segment_type)
SELECT c.company_id, s.name, s.kind FROM quarterly_seg s INNER JOIN companies c USING (ticker)
WHERE NOT EXISTS (SELECT 1 FROM company_segments x
                  WHERE x.company_id = c.company_id AND x.segment_name = s.name AND x.segment_type = s.kind);
INSERT INTO segment_dimension_mappings (segment_id, dimension_key)
SELECT cs.segment_id, unnest(s.keys)
FROM quarterly_seg s
INNER JOIN companies c USING (ticker)
INNER JOIN company_segments cs ON cs.company_id = c.company_id AND cs.segment_name = s.name AND cs.segment_type = s.kind;

-- Filings whose segment TAGS are wrong although the printed report is right. Their values are not
-- loaded; the reason is shown on the data page. Corrections are never made up.
CREATE TABLE segment_filing_exclusions (
    accession_number  TEXT NOT NULL,
    segment_type      TEXT NOT NULL,
    reason            TEXT NOT NULL,
    PRIMARY KEY (accession_number, segment_type)
);
INSERT INTO segment_filing_exclusions VALUES
 ('0000950170-23-013890', 'business',
  'Tesla 10-Q for Q1 2023: the XBRL tags swap automotive and energy segment revenue. The printed table shows $21,800M and $1,529M; the tags say the reverse.');

DROP VIEW v_segment_insights;
DROP VIEW v_segment_performance;
DROP VIEW v_segment_reconciliation;

-- -----------------------------------------------------------------------------
-- One row per part, period and FILING, for years and quarters.
-- basis = 'annual' | 'quarterly'. fiscal_quarter is 4 on annual rows.
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_values AS
WITH filed AS MATERIALIZED (
    SELECT o.company_id, s.segment_type, o.segment_id, o.filing_id, f.form_type, f.filed_date,
           p.period_type, p.fiscal_year, p.fiscal_quarter,
           max(o.value) FILTER (WHERE m.metric_code = 'revenue')          AS revenue,
           max(o.value) FILTER (WHERE m.metric_code = 'operating_income') AS operating_income,
           max(o.value) FILTER (WHERE m.metric_code = 'gross_profit')     AS gross_profit,
           max(t.value)                                                   AS total_revenue,
           max(p.fiscal_year) OVER (PARTITION BY o.filing_id)             AS filing_year
    FROM segment_observations o
    INNER JOIN company_segments s  USING (segment_id)
    INNER JOIN financial_metrics m USING (metric_id)
    INNER JOIN reporting_periods p USING (period_id)
    INNER JOIN filings f           ON f.filing_id = o.filing_id
    INNER JOIN financial_observations t ON t.filing_id = o.filing_id AND t.period_id = o.period_id
           AND t.metric_id = (SELECT metric_id FROM financial_metrics WHERE metric_code = 'revenue')
    GROUP BY o.company_id, s.segment_type, o.segment_id, o.filing_id, f.form_type, f.filed_date,
             p.period_type, p.fiscal_year, p.fiscal_quarter
), nine_months_or_year AS MATERIALIZED (         -- the two inputs of a derived Q4
    SELECT * FROM filed
    WHERE revenue IS NOT NULL
      AND (   (period_type = 'annual' AND form_type LIKE '10-K%')
           OR (period_type = 'ytd' AND fiscal_quarter = 3 AND form_type LIKE '10-Q%'))
), restated AS (                                 -- did this filing change what last year's filing said?
    SELECT cur.company_id, cur.segment_type, cur.period_type, cur.filing_id,
           bool_or(old.segment_id IS NULL
                   OR abs(cur.revenue - old.revenue) > 0.001 * cur.total_revenue
                   OR COALESCE(abs(cur.operating_income - old.operating_income) > 0.001 * cur.total_revenue, FALSE)) AS is_restated
    FROM nine_months_or_year cur
    INNER JOIN (SELECT DISTINCT company_id, segment_type, period_type, filing_year FROM nine_months_or_year) before
            ON before.company_id = cur.company_id AND before.segment_type = cur.segment_type
           AND before.period_type = cur.period_type AND before.filing_year = cur.filing_year - 1
    LEFT  JOIN nine_months_or_year old
            ON old.segment_id = cur.segment_id AND old.period_type = cur.period_type
           AND old.filing_year = cur.filing_year - 1 AND old.fiscal_year = cur.fiscal_year
    WHERE cur.fiscal_year = cur.filing_year - 1
    GROUP BY cur.company_id, cur.segment_type, cur.period_type, cur.filing_id
), fourth_quarter AS (
    SELECT y.company_id, y.segment_type, y.segment_id, y.fiscal_year, y.filing_id, n.filing_id AS nine_month_filing_id,
           y.revenue          - n.revenue          AS revenue,
           y.operating_income - n.operating_income AS operating_income,
           y.gross_profit     - n.gross_profit     AS gross_profit,
           y.total_revenue    - n.total_revenue    AS total_revenue,
           bool_and(y.segment_id IS NOT NULL AND n.segment_id IS NOT NULL AND y.revenue >= n.revenue) OVER part AS same_parts
    FROM (SELECT * FROM nine_months_or_year WHERE period_type = 'annual') y
    INNER JOIN nine_months_or_year n
            ON n.company_id = y.company_id AND n.segment_id = y.segment_id AND n.period_type = 'ytd'
           AND n.filing_year = y.filing_year AND n.fiscal_year = y.fiscal_year
    WINDOW part AS (PARTITION BY y.filing_id, n.filing_id, y.segment_type, y.fiscal_year)
), parts AS (
    SELECT filing_id, segment_type, fiscal_year, array_agg(segment_id ORDER BY segment_id) AS ids
    FROM nine_months_or_year GROUP BY filing_id, segment_type, fiscal_year
)
SELECT company_id, 'annual' AS basis, segment_type, segment_id, fiscal_year, 4 AS fiscal_quarter, filing_id,
       NULL::integer AS nine_month_filing_id, revenue, operating_income, gross_profit, total_revenue
FROM filed WHERE period_type = 'annual' AND form_type LIKE '10-K%'
UNION ALL
SELECT company_id, 'quarterly', segment_type, segment_id, fiscal_year, fiscal_quarter, filing_id,
       NULL, revenue, operating_income, gross_profit, total_revenue
FROM filed WHERE period_type = 'quarter' AND form_type LIKE '10-Q%'
UNION ALL
SELECT q.company_id, 'quarterly', q.segment_type, q.segment_id, q.fiscal_year, 4, q.filing_id,
       q.nine_month_filing_id, q.revenue, q.operating_income, q.gross_profit, q.total_revenue
FROM fourth_quarter q
INNER JOIN parts py ON py.filing_id = q.filing_id            AND py.segment_type = q.segment_type AND py.fiscal_year = q.fiscal_year
INNER JOIN parts pn ON pn.filing_id = q.nine_month_filing_id AND pn.segment_type = q.segment_type AND pn.fiscal_year = q.fiscal_year
LEFT  JOIN restated ry ON ry.filing_id = q.filing_id            AND ry.segment_type = q.segment_type
LEFT  JOIN restated rn ON rn.filing_id = q.nine_month_filing_id AND rn.segment_type = q.segment_type
WHERE q.same_parts AND py.ids = pn.ids
  AND (COALESCE(rn.is_restated, FALSE) OR NOT COALESCE(ry.is_restated, FALSE));   -- unknown only for the first year loaded

-- -----------------------------------------------------------------------------
-- Does each breakdown, as printed in each filing, add up to that filing's revenue?
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_reconciliation AS
SELECT v.company_id, c.ticker, v.basis, v.segment_type, v.fiscal_year, v.fiscal_quarter, v.filing_id, v.nine_month_filing_id,
       f.filed_date, f.form_type, f.document_url,
       sum(v.revenue) AS parts_revenue, v.total_revenue,
       abs(sum(v.revenue) - v.total_revenue) <= 0.01 * v.total_revenue AS reconciles
FROM v_segment_values v
INNER JOIN companies c USING (company_id)
INNER JOIN filings f   ON f.filing_id = v.filing_id
WHERE v.revenue IS NOT NULL
GROUP BY v.company_id, c.ticker, v.basis, v.segment_type, v.fiscal_year, v.fiscal_quarter, v.filing_id, v.nine_month_filing_id,
         f.filed_date, f.form_type, f.document_url, v.total_revenue;

-- -----------------------------------------------------------------------------
-- One row per part and period, from the newest filing that adds up. Growth is against the
-- same period a year earlier, with both sides from one filing (for Q4, one pair of filings).
-- Stored, because it takes seconds to compute. The ETL refreshes it at the end of every run.
-- -----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW v_segment_performance_all AS
WITH vals AS MATERIALIZED (
    SELECT * FROM v_segment_values WHERE revenue IS NOT NULL
), recon AS MATERIALIZED (
    SELECT * FROM v_segment_reconciliation WHERE reconciles
), chosen AS (
    SELECT DISTINCT ON (company_id, basis, segment_type, fiscal_year, fiscal_quarter) *
    FROM recon
    ORDER BY company_id, basis, segment_type, fiscal_year, fiscal_quarter, filed_date DESC
), pairs AS (                                    -- newest filing that shows this period AND the one a year before
    SELECT DISTINCT ON (cur.company_id, cur.basis, cur.segment_type, cur.fiscal_year, cur.fiscal_quarter)
           cur.company_id, cur.basis, cur.segment_type, cur.fiscal_year, cur.fiscal_quarter, cur.filing_id,
           cur.total_revenue AS cur_total, prev.total_revenue AS prev_total
    FROM recon cur
    INNER JOIN recon prev
            ON prev.company_id = cur.company_id AND prev.basis = cur.basis AND prev.segment_type = cur.segment_type
           AND prev.filing_id = cur.filing_id AND prev.fiscal_quarter = cur.fiscal_quarter
           AND prev.fiscal_year = cur.fiscal_year - 1
    ORDER BY cur.company_id, cur.basis, cur.segment_type, cur.fiscal_year, cur.fiscal_quarter, cur.filed_date DESC
), joined AS (
    SELECT c.company_id, c.ticker, c.basis, c.segment_type, c.fiscal_year, c.fiscal_quarter, c.total_revenue, c.parts_revenue,
           c.filed_date, c.form_type, c.document_url, c.nine_month_filing_id,
           w.segment_id, w.revenue, w.operating_income, w.gross_profit,
           g.prev_total, g.cur_total, old.revenue AS prior_revenue, new.revenue AS growth_revenue,
           -- comparable = the growth filing groups this period exactly as the chosen filing does
           bool_and(COALESCE(abs(new.revenue - w.revenue) <= 0.005 * c.total_revenue AND old.revenue IS NOT NULL, FALSE))
               OVER (PARTITION BY c.company_id, c.basis, c.segment_type, c.fiscal_year, c.fiscal_quarter) AS is_comparable,
           g.filing_id IS NOT NULL AS has_prior
    FROM chosen c
    INNER JOIN vals w   ON w.filing_id = c.filing_id AND w.basis = c.basis AND w.segment_type = c.segment_type
                       AND w.fiscal_year = c.fiscal_year AND w.fiscal_quarter = c.fiscal_quarter
    LEFT  JOIN pairs g  ON g.company_id = c.company_id AND g.basis = c.basis AND g.segment_type = c.segment_type
                       AND g.fiscal_year = c.fiscal_year AND g.fiscal_quarter = c.fiscal_quarter
    LEFT  JOIN vals new ON new.segment_id = w.segment_id AND new.filing_id = g.filing_id AND new.basis = c.basis
                       AND new.fiscal_year = c.fiscal_year AND new.fiscal_quarter = c.fiscal_quarter
    LEFT  JOIN vals old ON old.segment_id = w.segment_id AND old.filing_id = g.filing_id AND old.basis = c.basis
                       AND old.fiscal_year = c.fiscal_year - 1 AND old.fiscal_quarter = c.fiscal_quarter
), measured AS (
    SELECT j.*, s.segment_name, COALESCE(operating_income, gross_profit) AS segment_profit,
           CASE WHEN is_comparable THEN growth_revenue END AS comparable_revenue,
           CASE WHEN is_comparable THEN prior_revenue END  AS comparable_prior
    FROM joined j INNER JOIN company_segments s USING (segment_id)
)
SELECT m.company_id, ticker, basis, segment_type, segment_id, segment_name, fiscal_year, fiscal_quarter,
       revenue, total_revenue, total_revenue - parts_revenue AS unallocated_revenue,
       pct_of(revenue, total_revenue) AS revenue_share,
       RANK() OVER (PARTITION BY m.company_id, basis, segment_type, fiscal_year, fiscal_quarter ORDER BY revenue DESC) AS revenue_rank,
       is_comparable,
       CASE WHEN is_comparable THEN 'comparable' WHEN has_prior THEN 'regrouped' ELSE 'no prior period' END AS comparison,
       pct_change(comparable_revenue, comparable_prior)      AS revenue_growth,
       pct_of(comparable_revenue - comparable_prior, prev_total) AS growth_contribution,   -- percentage points
       CASE WHEN is_comparable THEN pct_change(cur_total, prev_total) END AS company_growth,
       operating_income, gross_profit, segment_profit,
       CASE WHEN operating_income IS NOT NULL THEN 'operating income'
            WHEN gross_profit     IS NOT NULL THEN 'gross profit' END AS profit_basis,
       pct_of(segment_profit, revenue)                       AS segment_margin,
       pct_of(segment_profit, sum(segment_profit) OVER part_all) AS profit_share,
       nine_month_filing_id IS NOT NULL                      AS is_derived,
       m.form_type, m.filed_date, m.document_url, n.document_url AS nine_month_document_url
FROM measured m
LEFT JOIN filings n ON n.filing_id = m.nine_month_filing_id
WINDOW part_all AS (PARTITION BY m.company_id, basis, segment_type, fiscal_year, fiscal_quarter);

CREATE UNIQUE INDEX ux_segment_performance ON v_segment_performance_all (company_id, basis, segment_id, fiscal_year, fiscal_quarter);

CREATE VIEW v_segment_performance           AS SELECT * FROM v_segment_performance_all WHERE basis = 'annual';
CREATE VIEW v_quarterly_segment_performance AS SELECT * FROM v_segment_performance_all WHERE basis = 'quarterly';

-- -----------------------------------------------------------------------------
-- Findings for years and quarters. Same rules as 005.
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_insights AS
WITH ranked AS (
    SELECT p.*, ROW_NUMBER() OVER (PARTITION BY company_id, basis, segment_type, fiscal_year, fiscal_quarter
                                   ORDER BY growth_contribution DESC NULLS LAST) AS driver_rank
    FROM v_segment_performance_all p
)
SELECT r.company_id, r.ticker, r.basis, r.fiscal_year, r.fiscal_quarter, r.segment_type, r.segment_name,
       i.rule_code, i.tone, i.headline, i.evidence
FROM ranked r
CROSS JOIN LATERAL (VALUES
    ('growth_driver', 'neutral',
      r.driver_rank = 1 AND r.company_growth >= 2 AND r.growth_contribution > 0 AND r.segment_name !~ '^(Other|Rest of)',
      r.segment_name || ' added the most growth',
      CASE WHEN round(r.growth_contribution, 1) > round(r.company_growth, 1)
           THEN format('It added %s percentage points. Other parts shrank, so the company grew %s%%.',
                       round(r.growth_contribution, 1), round(r.company_growth, 1))
           ELSE format('It contributed %s of the company''s %s percentage points of revenue growth.',
                       round(r.growth_contribution, 1), round(r.company_growth, 1)) END),
    ('profit_concentration', 'neutral',
      r.profit_basis = 'operating income' AND r.revenue_share < 50 AND r.profit_share BETWEEN r.revenue_share + 20 AND 100,
      r.segment_name || ' earns far more profit than its size suggests',
      format('It brought in %s%% of revenue but %s%% of combined segment operating income.',
             round(r.revenue_share, 1), round(r.profit_share, 1))),
    ('segment_loss', 'caution',
      r.operating_income < 0,
      r.segment_name || ' made an operating loss',
      format('The loss was $%sB on revenue of $%sB.', round(-r.operating_income / 1e9, 1), round(r.revenue / 1e9, 1))),
    ('part_shrank', 'caution',
      r.revenue_growth <= -5 AND r.revenue_share >= 5,
      r.segment_name || ' revenue fell',
      format('Revenue %s. It is %s%% of the company.', in_words(r.revenue_growth), round(r.revenue_share, 1)))
) AS i(rule_code, tone, fired, headline, evidence)
WHERE i.fired;
