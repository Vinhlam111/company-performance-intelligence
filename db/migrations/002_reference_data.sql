-- =============================================================================
-- 002_reference_data.sql  |  Companies, metric catalogue and XBRL tag mappings
-- Contains NO financial results: those arrive only through the ETL, from SEC data.
-- Adding a company = one row in companies + one in company_industries
-- (plus a tag override only if the filer uses an unusual XBRL tag).
-- =============================================================================
SET search_path = bi;

INSERT INTO industries (sector, industry_name) VALUES
 ('Information Technology', 'Consumer Electronics'),
 ('Information Technology', 'Software & Cloud'),
 ('Information Technology', 'Semiconductors'),
 ('Communication Services', 'Digital Advertising & Media'),
 ('Consumer Discretionary', 'E-commerce'),
 ('Consumer Discretionary', 'Automobiles'),
 ('Consumer Staples',       'Mass-Market Retail');

-- is_active: the MVP loads three companies chosen to stress the design - three
-- different fiscal year-ends and three very different margin structures.
INSERT INTO companies (ticker, cik, company_name, fiscal_year_end_month, fiscal_calendar_note,
                       business_model_note, investor_relations_url, is_active) VALUES
 ('AAPL','0000320193','Apple Inc.',9,
  'Fiscal year ends on the last Saturday of September (52 or 53 weeks).',
  'Premium hardware plus higher-margin services; most manufacturing is outsourced.',
  'https://investor.apple.com',TRUE),
 ('MSFT','0000789019','Microsoft Corporation',6,
  'Fiscal year ends June 30, six months ahead of the calendar year-end.',
  'Software subscriptions and cloud infrastructure; high gross margin, rising data center investment.',
  'https://www.microsoft.com/en-us/investor',TRUE),
 ('WMT','0000104169','Walmart Inc.',1,
  'Fiscal year ends January 31 and is named for the year it ends in, so fiscal 2025 is mostly calendar 2024.',
  'High-volume, low-margin retail; thin percentage margins are structural, not a sign of weakness.',
  'https://stock.walmart.com',TRUE),
 ('AMZN','0001018724','Amazon.com, Inc.',12,
  'Fiscal year equals the calendar year.',
  'Low-margin retail and logistics combined with high-margin cloud (AWS) and advertising.',
  'https://ir.aboutamazon.com',FALSE),
 ('TSLA','0001318605','Tesla, Inc.',12,
  'Fiscal year equals the calendar year.',
  'Capital-intensive vehicle manufacturing plus energy storage and services.',
  'https://ir.tesla.com',FALSE),
 ('GOOGL','0001652044','Alphabet Inc.',12,
  'Fiscal year equals the calendar year.',
  'Advertising-funded services plus a growing cloud business.',
  'https://abc.xyz/investor/',FALSE),
 ('META','0001326801','Meta Platforms, Inc.',12,
  'Fiscal year equals the calendar year.',
  'Advertising-funded social platforms; very high gross margin, heavy R&D.',
  'https://investor.atmeta.com',FALSE),
 ('NVDA','0001045810','NVIDIA Corporation',1,
  'Fiscal year ends on the last Sunday of January and is named for the year it ends in.',
  'Fabless chip designer; manufacturing is outsourced and demand is cyclical.',
  'https://investor.nvidia.com',FALSE);

INSERT INTO company_industries (company_id, industry_id, is_primary)
SELECT c.company_id, i.industry_id, m.is_primary
FROM (VALUES
  ('AAPL','Consumer Electronics',TRUE), ('MSFT','Software & Cloud',TRUE),
  ('WMT','Mass-Market Retail',TRUE),    ('WMT','E-commerce',FALSE),
  ('AMZN','E-commerce',TRUE),           ('AMZN','Software & Cloud',FALSE),
  ('TSLA','Automobiles',TRUE),          ('GOOGL','Digital Advertising & Media',TRUE),
  ('GOOGL','Software & Cloud',FALSE),   ('META','Digital Advertising & Media',TRUE),
  ('NVDA','Semiconductors',TRUE)
) AS m(ticker, industry_name, is_primary)
JOIN companies  c USING (ticker)
JOIN industries i USING (industry_name);

-- Splits since 2020. EPS from filings made before a split is divided by the ratio.
INSERT INTO stock_splits (company_id, effective_date, split_ratio)
SELECT c.company_id, s.effective_date::date, s.ratio
FROM (VALUES
  ('AAPL','2020-08-31',4), ('TSLA','2020-08-31',5),  ('NVDA','2021-07-20',4),
  ('AMZN','2022-06-06',20),('GOOGL','2022-07-18',20),('TSLA','2022-08-25',3),
  ('WMT','2024-02-26',3),  ('NVDA','2024-06-10',10)
) AS s(ticker, effective_date, ratio)
JOIN companies c USING (ticker);

INSERT INTO data_sources (source_code, source_name, base_url, description) VALUES
 ('SEC_COMPANYFACTS','SEC EDGAR XBRL Company Facts API','https://data.sec.gov/api/xbrl/companyfacts/',
  'Machine-readable values the company itself tagged in its 10-K and 10-Q filings.');

INSERT INTO financial_statements VALUES
 (1,'income_statement','Income statement','duration'),
 (2,'balance_sheet','Balance sheet','instant'),
 (3,'cash_flow','Cash flow statement','duration');

INSERT INTO financial_metrics (metric_code, metric_name, statement_id, unit, is_additive, is_required, definition) VALUES
 ('revenue','Revenue',1,'USD',TRUE,TRUE,'Total revenue, all sources, net of sales taxes.'),
 ('cost_of_revenue','Cost of revenue',1,'USD',TRUE,TRUE,'Direct cost of the goods and services sold.'),
 ('gross_profit','Gross profit',1,'USD',TRUE,FALSE,'As reported. When not tagged, SQL views compute revenue - cost of revenue.'),
 ('operating_expenses','Operating expenses',1,'USD',TRUE,FALSE,'Costs below gross profit, as reported. When not tagged, SQL views compute gross profit - operating income.'),
 ('operating_income','Operating income',1,'USD',TRUE,TRUE,'Profit from operations before interest, other income and tax.'),
 ('net_income','Net income',1,'USD',TRUE,TRUE,'Net income attributable to the parent company.'),
 ('eps_basic','EPS (basic)',1,'USD/shares',FALSE,TRUE,'Net income per weighted-average basic share.'),
 ('eps_diluted','EPS (diluted)',1,'USD/shares',FALSE,TRUE,'Net income per weighted-average diluted share.'),
 ('total_assets','Total assets',2,'USD',FALSE,TRUE,'Everything the company owns, at period end.'),
 ('total_liabilities','Total liabilities',2,'USD',FALSE,FALSE,'As reported. When not tagged, SQL views compute total assets - total equity - redeemable NCI.'),
 ('total_equity','Total equity',2,'USD',FALSE,TRUE,'Shareholders'' equity including non-controlling interests.'),
 ('redeemable_nci','Redeemable non-controlling interest',2,'USD',FALSE,FALSE,'Temporary equity shown between liabilities and equity. Only some companies have it.'),
 ('cash_and_equivalents','Cash and cash equivalents',2,'USD',FALSE,TRUE,'Cash plus instruments maturing within ~3 months. Excludes marketable securities.'),
 ('operating_cash_flow','Operating cash flow',3,'USD',TRUE,TRUE,'Net cash provided by operating activities.'),
 ('capital_expenditures','Capital expenditures',3,'USD',TRUE,TRUE,'Cash paid for property and equipment, stored as a positive outflow.');

INSERT INTO metric_tag_mappings (metric_id, xbrl_tag, priority)
SELECT m.metric_id, t.tag, t.priority
FROM (VALUES
 -- "Revenues" is the all-in total. The contract tag comes second because at some
 -- filers (e.g. Walmart) it excludes other income streams such as memberships.
 ('revenue','Revenues',1),
 ('revenue','RevenueFromContractWithCustomerExcludingAssessedTax',2),
 ('revenue','SalesRevenueNet',3),
 ('cost_of_revenue','CostOfRevenue',1),
 ('cost_of_revenue','CostOfGoodsAndServicesSold',2),
 ('gross_profit','GrossProfit',1),
 ('operating_expenses','OperatingExpenses',1),
 ('operating_income','OperatingIncomeLoss',1),
 ('net_income','NetIncomeLoss',1),
 ('eps_basic','EarningsPerShareBasic',1),
 ('eps_diluted','EarningsPerShareDiluted',1),
 ('total_assets','Assets',1),
 ('total_liabilities','Liabilities',1),
 ('total_equity','StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest',1),
 ('total_equity','StockholdersEquity',2),
 ('redeemable_nci','RedeemableNoncontrollingInterestEquityCarryingAmount',1),
 ('cash_and_equivalents','CashAndCashEquivalentsAtCarryingValue',1),
 ('operating_cash_flow','NetCashProvidedByUsedInOperatingActivities',1),
 ('capital_expenditures','PaymentsToAcquirePropertyPlantAndEquipment',1),
 ('capital_expenditures','PaymentsToAcquireProductiveAssets',2)
) AS t(metric_code, tag, priority)
JOIN financial_metrics m USING (metric_code);
