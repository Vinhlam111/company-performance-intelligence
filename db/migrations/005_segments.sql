-- =============================================================================
-- 005_segments.sql  |  Revenue and profit by business segment, product and region
--
-- The company facts API leaves these out, so they are read from the XBRL file inside each
-- 10-K, where a number carries dimensions such as "segment = AWS". Three rules keep them honest:
--   1. company_segments lists only the PARTS of a breakdown. Filings also tag subtotals
--      (NVIDIA "Data Center" = "Compute" + "Networking"); listing both would double count.
--   2. A breakdown is used only if its parts add up to within 1% of total revenue in the same
--      filing. The remainder is shown as `unallocated_revenue`, never spread over the parts. (Real
--      cases: Alphabet's hedging gains and, before fiscal 2023, Walmart's membership income.)
--   3. Growth compares two years inside ONE filing, and is left blank if a newer filing has
--      since regrouped the parts. Otherwise a reorganization would look like growth.
-- =============================================================================
SET search_path = bi;

INSERT INTO data_sources (source_code, source_name, base_url, description) VALUES
 ('SEC_XBRL_INSTANCE', 'XBRL instance document of each 10-K', 'https://www.sec.gov/Archives/edgar/data/',
  'The full tagged filing, including the segment, product and region dimensions the company facts API omits.');

ALTER TABLE company_segments DROP COLUMN xbrl_member;           -- replaced by the mapping table
ALTER TABLE company_segments ADD UNIQUE (segment_id, company_id);

CREATE TABLE segment_dimension_mappings (       -- how each part is tagged; several rows = renamed over time
    segment_id     INTEGER NOT NULL REFERENCES company_segments ON DELETE CASCADE,
    dimension_key  TEXT    NOT NULL,             -- e.g. product=AdvertisingMember|segment=FamilyOfAppsMember
    PRIMARY KEY (segment_id, dimension_key)
);

CREATE TABLE segment_observations (              -- grain: part x metric x fiscal year x filing
    segment_observation_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_id     INTEGER  NOT NULL,
    segment_id     INTEGER  NOT NULL,
    period_id      INTEGER  NOT NULL,
    filing_id      INTEGER  NOT NULL,
    metric_id      SMALLINT NOT NULL REFERENCES financial_metrics,
    source_id      SMALLINT NOT NULL REFERENCES data_sources,
    value          NUMERIC(24,4) NOT NULL,
    unit           TEXT     NOT NULL,
    xbrl_tag       TEXT     NOT NULL,
    dimension_key  TEXT     NOT NULL,
    run_id         INTEGER  NOT NULL REFERENCES etl_runs,
    FOREIGN KEY (segment_id, company_id) REFERENCES company_segments (segment_id, company_id) ON DELETE CASCADE,
    FOREIGN KEY (period_id, company_id)  REFERENCES reporting_periods (period_id, company_id) ON DELETE CASCADE,
    FOREIGN KEY (filing_id, company_id)  REFERENCES filings (filing_id, company_id) ON DELETE CASCADE,
    UNIQUE (segment_id, period_id, metric_id, filing_id)
);
CREATE INDEX ix_segobs_company_period ON segment_observations (company_id, period_id);
CREATE INDEX ix_segobs_filing         ON segment_observations (filing_id);

-- ---------- Catalogue ------------------------------------------------------------
CREATE TEMP TABLE seg (ticker TEXT, kind TEXT, name TEXT, keys TEXT[]) ON COMMIT DROP;
INSERT INTO seg VALUES
 -- Apple's reportable segments are regions
 ('AAPL','business','Americas',             '{segment=AmericasSegmentMember}'),
 ('AAPL','business','Europe',               '{segment=EuropeSegmentMember}'),
 ('AAPL','business','Greater China',        '{segment=GreaterChinaSegmentMember}'),
 ('AAPL','business','Japan',                '{segment=JapanSegmentMember}'),
 ('AAPL','business','Rest of Asia Pacific', '{segment=RestOfAsiaPacificSegmentMember}'),
 ('AAPL','product','iPhone',   '{product=IPhoneMember}'),
 ('AAPL','product','Mac',      '{product=MacMember}'),
 ('AAPL','product','iPad',     '{product=IPadMember}'),
 ('AAPL','product','Wearables, home and accessories', '{product=WearablesHomeandAccessoriesMember}'),
 ('AAPL','product','Services', '{product=ServiceMember}'),
 ('AAPL','geographic','United States', '{region=US}'),
 ('AAPL','geographic','China',         '{region=CN}'),
 ('AAPL','geographic','Other countries', '{region=OtherCountriesMember}'),

 ('AMZN','business','North America', '{segment=NorthAmericaSegmentMember}'),
 ('AMZN','business','International', '{segment=InternationalSegmentMember}'),
 ('AMZN','business','AWS',           '{segment=AmazonWebServicesSegmentMember}'),
 ('AMZN','product','Online stores',               '{product=OnlineStoresMember}'),
 ('AMZN','product','Physical stores',             '{product=PhysicalStoresMember}'),
 ('AMZN','product','Third-party seller services', '{product=ThirdPartySellerServicesMember}'),
 ('AMZN','product','Advertising',                 '{product=AdvertisingMember}'),
 ('AMZN','product','Subscriptions',               '{product=SubscriptionServicesMember}'),
 ('AMZN','product','AWS',                         '{product=AmazonWebServicesMember}'),
 ('AMZN','product','Other',                       '{product=OtherServicesMember}'),
 ('AMZN','geographic','United States',  '{region=US}'),
 ('AMZN','geographic','Germany',        '{region=DE}'),
 ('AMZN','geographic','United Kingdom', '{region=GB}'),
 ('AMZN','geographic','Japan',          '{region=JP}'),
 ('AMZN','geographic','Rest of world',  '{region=NonUsMember}'),

 ('GOOGL','business','Google Services', '{segment=GoogleServicesMember}'),
 ('GOOGL','business','Google Cloud',    '{segment=GoogleCloudMember}'),
 ('GOOGL','business','Other Bets',      '{segment=AllOtherSegmentsMember}'),
 ('GOOGL','product','Search and other', '{product=GoogleSearchOtherMember|segment=GoogleServicesMember}'),
 ('GOOGL','product','YouTube ads',      '{product=YouTubeAdvertisingRevenueMember|segment=GoogleServicesMember}'),
 ('GOOGL','product','Google Network',   '{product=GoogleNetworkMember|segment=GoogleServicesMember,product=GoogleNetworkMembersPropertiesMember|segment=GoogleServicesMember}'),
 ('GOOGL','product','Subscriptions, platforms and devices',
     '{product=SubscriptionsPlatformsAndDevicesRevenueMember|segment=GoogleServicesMember,product=OtherRevenuesMember|segment=GoogleServicesMember}'),
 ('GOOGL','product','Google Cloud',     '{segment=GoogleCloudMember}'),
 ('GOOGL','product','Other Bets',       '{segment=AllOtherSegmentsMember}'),
 ('GOOGL','geographic','United States',  '{region=US}'),
 ('GOOGL','geographic','Europe, Middle East and Africa', '{region=EMEAMember}'),
 ('GOOGL','geographic','Asia Pacific',   '{region=AsiaPacificMember}'),
 ('GOOGL','geographic','Other Americas', '{region=AmericasExcludingUnitedStatesMember}'),

 ('META','business','Family of Apps', '{segment=FamilyOfAppsMember}'),
 ('META','business','Reality Labs',   '{segment=RealityLabsMember}'),
 ('META','product','Advertising',        '{product=AdvertisingMember|segment=FamilyOfAppsMember,product=AdvertisingMember}'),
 ('META','product','Other app revenue',  '{product=ServiceOtherMember|segment=FamilyOfAppsMember,product=ServiceOtherMember}'),
 ('META','product','Reality Labs',       '{segment=RealityLabsMember}'),
 ('META','geographic','US and Canada', '{region=USCanadaMember}'),
 ('META','geographic','Europe',        '{region=EuropeMember}'),
 ('META','geographic','Asia Pacific',  '{region=AsiaPacificMember}'),
 ('META','geographic','Rest of world', '{region=RestOfWorldMember}'),

 ('MSFT','business','Productivity and Business Processes', '{segment=ProductivityAndBusinessProcessesMember}'),
 ('MSFT','business','Intelligent Cloud',       '{segment=IntelligentCloudMember}'),
 ('MSFT','business','More Personal Computing', '{segment=MorePersonalComputingMember}'),
 ('MSFT','product','Server products and cloud services', '{product=ServerProductsAndCloudServicesMember}'),
 ('MSFT','product','Microsoft 365 Commercial', '{product=MicrosoftThreeSixFiveCommercialProductsAndCloudServicesMember}'),
 ('MSFT','product','Microsoft 365 Consumer',   '{product=MicrosoftThreeSixFiveConsumerProductsAndCloudServicesMember}'),
 ('MSFT','product','Office products and cloud services', '{product=OfficeProductsAndCloudServicesMember}'),
 ('MSFT','product','Gaming',                   '{product=GamingMember,product=XBOXMember}'),
 ('MSFT','product','LinkedIn',                 '{product=LinkedInCorporationMember}'),
 ('MSFT','product','Windows and Devices',      '{product=WindowsAndDevicesMember}'),
 ('MSFT','product','Windows',                  '{product=WindowsMember}'),
 ('MSFT','product','Devices',                  '{product=DevicesMember}'),
 ('MSFT','product','Search and news advertising', '{product=SearchAdvertisingMember,product=SearchAndNewsAdvertisingMember}'),
 ('MSFT','product','Dynamics',                 '{product=DynamicsProductsAndCloudServicesMember,product=DynamicsMember}'),
 ('MSFT','product','Enterprise and partner services', '{product=EnterpriseAndPartnerServicesMember,product=EnterpriseServicesMember}'),
 ('MSFT','product','Other',                    '{product=OtherProductsAndServicesMember}'),
 ('MSFT','geographic','United States',   '{region=US}'),
 ('MSFT','geographic','Other countries', '{region=NonUsMember}'),

 ('NVDA','business','Compute & Networking', '{segment=ComputeAndNetworkingSegmentMember,segment=ComputeAndNetworkingMember}'),
 ('NVDA','business','Graphics',             '{segment=GraphicsSegmentMember,segment=GraphicsMember}'),
 ('NVDA','business','GPU',                  '{segment=GpuMember}'),
 ('NVDA','business','Tegra Processor',      '{segment=TegraProcessorMember}'),
 ('NVDA','product','Data Center',                '{product=DataCenterMember}'),
 ('NVDA','product','Gaming',                     '{product=GamingMember}'),
 ('NVDA','product','Professional Visualization', '{product=ProfessionalVisualizationMember}'),
 ('NVDA','product','Automotive',                 '{product=AutomotiveMember}'),
 ('NVDA','product','OEM and other',              '{product=OEMAndOtherMember,product=OEMandIPMember}'),
 ('NVDA','geographic','United States', '{region=US}'),
 ('NVDA','geographic','Taiwan',        '{region=TW}'),
 ('NVDA','geographic','China',         '{region=ChinaIncludingHongKongMember,region=CN}'),
 ('NVDA','geographic','Singapore',     '{region=SG}'),
 ('NVDA','geographic','Europe',        '{region=EuropeMember}'),
 ('NVDA','geographic','Other Asia Pacific', '{region=OtherAsiaPacificMember}'),
 ('NVDA','geographic','Other countries',    '{region=OtherCountriesMember}'),

 -- Tesla's automotive segment includes services; its automotive product line does not
 ('TSLA','business','Automotive and services',       '{segment=AutomotiveSegmentMember}'),
 ('TSLA','business','Energy generation and storage', '{segment=EnergyGenerationAndStorageSegmentMember}'),
 ('TSLA','product','Automotive',                     '{product=AutomotiveRevenuesMember}'),
 ('TSLA','product','Energy generation and storage',  '{product=EnergyGenerationAndStorageMember}'),
 ('TSLA','product','Services and other',             '{product=ServicesAndOtherMember}'),
 ('TSLA','geographic','United States',   '{region=US}'),
 ('TSLA','geographic','China',           '{region=CN}'),
 ('TSLA','geographic','Other countries', '{region=OtherCountriesMember,region=OtherInternationalMember}'),

 -- Walmart splits products only within each segment, on net sales, so it has no company-wide product view
 ('WMT','business','Walmart U.S.',          '{segment=WalmartUSMember}'),
 ('WMT','business','Walmart International', '{segment=WalmartInternationalMember}'),
 ('WMT','business','Sam''s Club U.S.',      '{segment=SamsClubUSMember,segment=SamsClubMember}'),
 ('WMT','geographic','United States',       '{region=US}'),
 ('WMT','geographic','Other countries',     '{region=NonUsMember,region=WalmartInternationalMember}');

INSERT INTO company_segments (company_id, segment_name, segment_type)
SELECT c.company_id, s.name, s.kind FROM seg s INNER JOIN companies c USING (ticker);
INSERT INTO segment_dimension_mappings (segment_id, dimension_key)
SELECT cs.segment_id, unnest(s.keys)
FROM seg s
INNER JOIN companies c USING (ticker)
INNER JOIN company_segments cs ON cs.company_id = c.company_id AND cs.segment_name = s.name AND cs.segment_type = s.kind;

-- -----------------------------------------------------------------------------
-- Does each breakdown, as printed in each filing, add up to that filing's revenue?
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_reconciliation AS
SELECT o.company_id, c.ticker, s.segment_type, p.fiscal_year, o.period_id, o.filing_id, f.filed_date, f.document_url,
       sum(o.value) AS parts_revenue, t.value AS total_revenue,
       abs(sum(o.value) - t.value) <= 0.01 * t.value AS reconciles
FROM segment_observations o
INNER JOIN company_segments s  USING (segment_id)
INNER JOIN financial_metrics m ON m.metric_id = o.metric_id AND m.metric_code = 'revenue'
INNER JOIN companies c         ON c.company_id = o.company_id
INNER JOIN reporting_periods p ON p.period_id = o.period_id
INNER JOIN filings f           ON f.filing_id = o.filing_id
INNER JOIN financial_observations t ON t.filing_id = o.filing_id AND t.period_id = o.period_id AND t.metric_id = o.metric_id
GROUP BY o.company_id, c.ticker, s.segment_type, p.fiscal_year, o.period_id, o.filing_id, f.filed_date, f.document_url, t.value;

-- -----------------------------------------------------------------------------
-- One row per part and fiscal year, from the newest filing that adds up.
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_performance AS
WITH chosen AS (
    SELECT DISTINCT ON (company_id, segment_type, fiscal_year) *
    FROM v_segment_reconciliation
    WHERE reconciles
    ORDER BY company_id, segment_type, fiscal_year, filed_date DESC
), pairs AS (                                    -- newest filing that shows this year AND the one before
    SELECT DISTINCT ON (cur.company_id, cur.segment_type, cur.fiscal_year)
           cur.company_id, cur.segment_type, cur.fiscal_year, cur.filing_id,
           cur.period_id AS cur_period, prev.period_id AS prev_period,
           cur.total_revenue AS cur_total, prev.total_revenue AS prev_total
    FROM v_segment_reconciliation cur
    INNER JOIN v_segment_reconciliation prev
            ON prev.company_id = cur.company_id AND prev.segment_type = cur.segment_type
           AND prev.filing_id = cur.filing_id AND prev.fiscal_year = cur.fiscal_year - 1
    WHERE cur.reconciles AND prev.reconciles
    ORDER BY cur.company_id, cur.segment_type, cur.fiscal_year, cur.filed_date DESC
), wide AS (
    SELECT o.company_id, s.segment_type, o.segment_id, s.segment_name, o.period_id, o.filing_id,
           max(o.value) FILTER (WHERE m.metric_code = 'revenue')          AS revenue,
           max(o.value) FILTER (WHERE m.metric_code = 'operating_income') AS operating_income,
           max(o.value) FILTER (WHERE m.metric_code = 'gross_profit')     AS gross_profit
    FROM segment_observations o
    INNER JOIN company_segments s  USING (segment_id)
    INNER JOIN financial_metrics m USING (metric_id)
    GROUP BY o.company_id, s.segment_type, o.segment_id, s.segment_name, o.period_id, o.filing_id
), joined AS (
    SELECT c.company_id, c.ticker, c.segment_type, c.fiscal_year, c.total_revenue, c.parts_revenue, c.filed_date, c.document_url,
           w.segment_id, w.segment_name, w.revenue, w.operating_income, w.gross_profit,
           g.prev_total, g.cur_total, old.revenue AS prior_revenue, new.revenue AS growth_revenue,   -- both from one filing
           -- comparable = the growth filing groups this year exactly as the chosen filing does
           bool_and(COALESCE(abs(new.revenue - w.revenue) <= 0.005 * c.total_revenue AND old.revenue IS NOT NULL, FALSE))
               OVER (PARTITION BY c.company_id, c.segment_type, c.fiscal_year) AS is_comparable
    FROM chosen c
    INNER JOIN wide w   ON w.company_id = c.company_id AND w.segment_type = c.segment_type
                       AND w.period_id = c.period_id AND w.filing_id = c.filing_id AND w.revenue IS NOT NULL
    LEFT  JOIN pairs g  ON g.company_id = c.company_id AND g.segment_type = c.segment_type AND g.fiscal_year = c.fiscal_year
    LEFT  JOIN wide new ON new.segment_id = w.segment_id AND new.period_id = g.cur_period  AND new.filing_id = g.filing_id
    LEFT  JOIN wide old ON old.segment_id = w.segment_id AND old.period_id = g.prev_period AND old.filing_id = g.filing_id
), measured AS (
    SELECT j.*, COALESCE(operating_income, gross_profit) AS segment_profit,
           CASE WHEN is_comparable THEN growth_revenue END AS comparable_revenue,
           CASE WHEN is_comparable THEN prior_revenue END  AS comparable_prior
    FROM joined j
)
SELECT company_id, ticker, segment_type, segment_id, segment_name, fiscal_year,
       revenue, total_revenue, total_revenue - parts_revenue AS unallocated_revenue,
       pct_of(revenue, total_revenue) AS revenue_share,
       RANK() OVER (PARTITION BY company_id, segment_type, fiscal_year ORDER BY revenue DESC) AS revenue_rank,
       is_comparable,
       pct_change(comparable_revenue, comparable_prior)                 AS revenue_growth,
       pct_of(comparable_revenue - comparable_prior, prev_total)        AS growth_contribution,   -- percentage points
       CASE WHEN is_comparable THEN pct_change(cur_total, prev_total) END AS company_growth,
       operating_income, gross_profit, segment_profit,
       CASE WHEN operating_income IS NOT NULL THEN 'operating income'
            WHEN gross_profit     IS NOT NULL THEN 'gross profit' END AS profit_basis,
       pct_of(segment_profit, revenue)                       AS segment_margin,
       pct_of(segment_profit, sum(segment_profit) OVER part_all) AS profit_share,
       filed_date, document_url
FROM measured
WINDOW part_all AS (PARTITION BY company_id, segment_type, fiscal_year);

-- -----------------------------------------------------------------------------
-- Segment findings: same idea as v_business_insights. Each rule states its evidence.
-- Catch-all parts ("Other", "Rest of ...") are never named as the driver.
-- -----------------------------------------------------------------------------
CREATE VIEW v_segment_insights AS
WITH ranked AS (
    SELECT p.*, ROW_NUMBER() OVER (PARTITION BY company_id, segment_type, fiscal_year
                                   ORDER BY growth_contribution DESC NULLS LAST) AS driver_rank
    FROM v_segment_performance p
)
SELECT r.company_id, r.ticker, r.fiscal_year, r.segment_type, r.segment_name, i.rule_code, i.tone, i.headline, i.evidence
FROM ranked r
CROSS JOIN LATERAL (VALUES
    ('growth_driver', 'neutral',
      r.driver_rank = 1 AND r.company_growth >= 2 AND r.growth_contribution > 0 AND r.segment_name !~ '^(Other|Rest of)',
      r.segment_name || ' added the most growth',
      format('It contributed %s of the company''s %s percentage points of revenue growth.',
             round(r.growth_contribution, 1), round(r.company_growth, 1))),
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
