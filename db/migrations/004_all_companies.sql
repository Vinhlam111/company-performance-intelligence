-- =============================================================================
-- 004_all_companies.sql  |  Activates all eight companies, with two corrections
-- that loading Tesla showed were needed:
--   1. Balance sheets come from ONE filing. Tesla re-filed its 2024 quarterly equity after
--      an accounting change, but not the matching total assets. Taking the newest value of
--      each line on its own mixed two versions of the same balance sheet. A filing that
--      shows the full balance sheet for a date is now preferred over a later partial one.
--   2. Convertible notes can sit between liabilities and equity, beside redeemable NCI.
-- It also adds an insight rule for a sharp fall in operating income, and comparability notes.
-- The view definitions repeat 003 with only these changes.
-- =============================================================================
SET search_path = bi;

UPDATE companies SET is_active = TRUE;
UPDATE companies SET business_model_note = business_model_note ||
    ' Fulfillment and technology costs are operating expenses here, so gross margin looks high for a retailer.'
WHERE ticker = 'AMZN';
UPDATE companies SET business_model_note = business_model_note ||
    ' Capital expenditures include purchased intangible assets.'
WHERE ticker = 'NVDA';

INSERT INTO financial_metrics (metric_code, metric_name, statement_id, unit, is_additive, is_required, definition)
VALUES ('other_temporary_equity', 'Other temporary equity', 2, 'USD', FALSE, FALSE,
        'Equity-classified items outside permanent equity other than redeemable NCI, such as convertible notes.');
INSERT INTO metric_tag_mappings (metric_id, xbrl_tag, priority)
SELECT metric_id, 'TemporaryEquityCarryingAmountAttributableToParent', 1
FROM financial_metrics WHERE metric_code = 'other_temporary_equity';

CREATE OR REPLACE VIEW v_current_facts AS
WITH candidates AS (
    SELECT o.*, f.filed_date, f.form_type, f.accession_number, f.document_url,
           -- TRUE when this filing shows the whole balance sheet for this date
           p.period_type = 'instant' AND bool_or(m.metric_code = 'total_assets')
               OVER (PARTITION BY o.period_id, o.filing_id) AS is_full_balance_sheet
    FROM financial_observations o
    INNER JOIN filings f           ON f.filing_id = o.filing_id
    INNER JOIN reporting_periods p ON p.period_id = o.period_id
    INNER JOIN financial_metrics m ON m.metric_id = o.metric_id
), ranked AS (
    SELECT c.*, ROW_NUMBER() OVER (PARTITION BY period_id, metric_id
                                   ORDER BY is_full_balance_sheet DESC, filed_date DESC, accession_number DESC) AS recency
    FROM candidates c
)
SELECT c.company_id, c.ticker, p.period_id, p.period_type, p.start_date, p.end_date,
       p.fiscal_year, p.fiscal_quarter, m.metric_code, m.is_additive,
       r.value AS reported_value,
       CASE WHEN m.unit = 'USD/shares'
            THEN round(r.value / COALESCE((SELECT exp(sum(ln(s.split_ratio)))
                                           FROM stock_splits s
                                           WHERE s.company_id = c.company_id
                                             AND s.effective_date > r.filed_date), 1), 4)
            ELSE r.value END AS value,
       r.unit, r.xbrl_tag, r.form_type, r.filed_date, r.accession_number, r.document_url
FROM ranked r
INNER JOIN reporting_periods p ON p.period_id = r.period_id
INNER JOIN companies c         ON c.company_id = r.company_id
INNER JOIN financial_metrics m ON m.metric_id = r.metric_id
WHERE r.recency = 1;

CREATE OR REPLACE VIEW v_annual_financials AS
WITH pivot AS (
    SELECT company_id, ticker, fiscal_year,
        min(start_date) FILTER (WHERE period_type = 'annual') AS start_date,
        max(end_date)                                         AS end_date,
        max(value) FILTER (WHERE metric_code = 'revenue')              AS revenue,
        max(value) FILTER (WHERE metric_code = 'cost_of_revenue')      AS cost_of_revenue,
        max(value) FILTER (WHERE metric_code = 'gross_profit')         AS gross_profit_r,
        max(value) FILTER (WHERE metric_code = 'operating_expenses')   AS operating_expenses_r,
        max(value) FILTER (WHERE metric_code = 'operating_income')     AS operating_income,
        max(value) FILTER (WHERE metric_code = 'net_income')           AS net_income,
        max(value) FILTER (WHERE metric_code = 'eps_basic')            AS eps_basic,
        max(value) FILTER (WHERE metric_code = 'eps_diluted')          AS eps_diluted,
        max(value) FILTER (WHERE metric_code = 'total_assets')         AS total_assets,
        max(value) FILTER (WHERE metric_code = 'total_liabilities')    AS total_liabilities_r,
        max(value) FILTER (WHERE metric_code = 'total_equity')         AS total_equity,
        max(value) FILTER (WHERE metric_code = 'redeemable_nci')       AS redeemable_nci,
        max(value) FILTER (WHERE metric_code = 'other_temporary_equity') AS other_temporary_equity,
        max(value) FILTER (WHERE metric_code = 'cash_and_equivalents') AS cash_and_equivalents,
        max(value) FILTER (WHERE metric_code = 'operating_cash_flow')  AS operating_cash_flow,
        max(value) FILTER (WHERE metric_code = 'capital_expenditures') AS capital_expenditures
    FROM v_current_facts
    WHERE period_type = 'annual' OR (period_type = 'instant' AND fiscal_quarter = 4)
    GROUP BY company_id, ticker, fiscal_year
    HAVING count(*) FILTER (WHERE period_type = 'annual') > 0     -- drop balance-sheet-only years
)
SELECT company_id, ticker, fiscal_year, start_date, end_date, revenue, cost_of_revenue,
       COALESCE(gross_profit_r, revenue - cost_of_revenue) AS gross_profit,
       COALESCE(operating_expenses_r,
                COALESCE(gross_profit_r, revenue - cost_of_revenue) - operating_income) AS operating_expenses,
       operating_income, net_income, eps_basic, eps_diluted,
       total_assets,
       COALESCE(total_liabilities_r, total_assets - total_equity - COALESCE(redeemable_nci, 0) - COALESCE(other_temporary_equity, 0)) AS total_liabilities,
       total_equity, cash_and_equivalents, operating_cash_flow, capital_expenditures,
       operating_cash_flow - capital_expenditures AS free_cash_flow,
       gross_profit_r       IS NULL AS gross_profit_is_calculated,
       operating_expenses_r IS NULL AS operating_expenses_is_calculated,
       total_liabilities_r  IS NULL AS total_liabilities_is_calculated
FROM pivot;

CREATE OR REPLACE VIEW v_quarterly_financials AS
WITH combined AS (
    SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter, start_date, end_date, value, is_derived
    FROM v_quarterly_facts
    UNION ALL
    SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter, NULL, end_date, value, FALSE
    FROM v_current_facts WHERE period_type = 'instant'
), pivot AS (
    SELECT company_id, ticker, fiscal_year, fiscal_quarter,
        min(start_date) AS start_date, max(end_date) AS end_date,
        max(value) FILTER (WHERE metric_code = 'revenue')              AS revenue,
        max(value) FILTER (WHERE metric_code = 'cost_of_revenue')      AS cost_of_revenue,
        max(value) FILTER (WHERE metric_code = 'gross_profit')         AS gross_profit_r,
        max(value) FILTER (WHERE metric_code = 'operating_expenses')   AS operating_expenses_r,
        max(value) FILTER (WHERE metric_code = 'operating_income')     AS operating_income,
        max(value) FILTER (WHERE metric_code = 'net_income')           AS net_income,
        max(value) FILTER (WHERE metric_code = 'eps_basic')            AS eps_basic,
        max(value) FILTER (WHERE metric_code = 'eps_diluted')          AS eps_diluted,
        max(value) FILTER (WHERE metric_code = 'total_assets')         AS total_assets,
        max(value) FILTER (WHERE metric_code = 'total_liabilities')    AS total_liabilities_r,
        max(value) FILTER (WHERE metric_code = 'total_equity')         AS total_equity,
        max(value) FILTER (WHERE metric_code = 'redeemable_nci')       AS redeemable_nci,
        max(value) FILTER (WHERE metric_code = 'other_temporary_equity') AS other_temporary_equity,
        max(value) FILTER (WHERE metric_code = 'cash_and_equivalents') AS cash_and_equivalents,
        max(value) FILTER (WHERE metric_code = 'operating_cash_flow')  AS operating_cash_flow,
        max(value) FILTER (WHERE metric_code = 'capital_expenditures') AS capital_expenditures,
        bool_or(is_derived) FILTER (WHERE metric_code = 'revenue')     AS is_derived
    FROM combined
    GROUP BY company_id, ticker, fiscal_year, fiscal_quarter
    HAVING count(start_date) > 0
)
SELECT company_id, ticker, fiscal_year, fiscal_quarter, start_date, end_date,
       -- Calendar quarter holding the period's midpoint: lines up different fiscal calendars.
       EXTRACT(YEAR    FROM start_date + (end_date - start_date) / 2)::INT AS calendar_year,
       EXTRACT(QUARTER FROM start_date + (end_date - start_date) / 2)::INT AS calendar_quarter,
       revenue, cost_of_revenue,
       COALESCE(gross_profit_r, revenue - cost_of_revenue) AS gross_profit,
       COALESCE(operating_expenses_r,
                COALESCE(gross_profit_r, revenue - cost_of_revenue) - operating_income) AS operating_expenses,
       operating_income, net_income, eps_basic, eps_diluted, total_assets,
       COALESCE(total_liabilities_r, total_assets - total_equity - COALESCE(redeemable_nci, 0) - COALESCE(other_temporary_equity, 0)) AS total_liabilities,
       total_equity, cash_and_equivalents, operating_cash_flow, capital_expenditures,
       operating_cash_flow - capital_expenditures AS free_cash_flow,
       is_derived
FROM pivot;

CREATE OR REPLACE VIEW v_business_insights AS
WITH base AS (
    SELECT p.*, 'annual' AS basis, NULL::INT AS fiscal_quarter, 'FY' || p.fiscal_year AS label,
           LAG(operating_cash_flow) OVER w AS prev_ocf, LAG(net_income) OVER w AS prev_ni,
           LAG(capex_intensity) OVER w AS prev_capex_intensity, LAG(revenue) OVER w AS prev_revenue
    FROM v_annual_performance p
    WINDOW w AS (PARTITION BY company_id ORDER BY fiscal_year)
)
SELECT b.company_id, b.ticker, b.basis, b.fiscal_year, b.fiscal_quarter, b.label,
       r.rule_code, r.tone, r.headline, r.evidence
FROM base b
CROSS JOIN LATERAL (VALUES
    ('growth_with_margin_pressure', 'caution',
      b.revenue_growth > 0 AND b.operating_margin_change <= -0.5,
      'Revenue grew while operating margin declined',
      format('Revenue rose %s%% but operating margin fell %s pp to %s%%.',
             b.revenue_growth, abs(b.operating_margin_change), b.operating_margin)),
    ('growth_with_margin_expansion', 'positive',
      b.revenue_growth > 0 AND b.operating_margin_change >= 0.5,
      'Growth came with better profitability',
      format('Revenue rose %s%% and operating margin widened %s pp to %s%%.',
             b.revenue_growth, b.operating_margin_change, b.operating_margin)),
    ('opex_outpaced_revenue', 'caution',
      b.opex_growth - b.revenue_growth >= 2,
      'Operating expenses grew faster than revenue',
      format('Operating expenses %s while revenue %s. They now take %s%% of revenue.',
             in_words(b.opex_growth), in_words(b.revenue_growth), b.opex_ratio)),
    ('operating_leverage', 'positive',
      b.revenue_growth - b.opex_growth >= 2 AND b.revenue_growth > 0,
      'Operating expenses grew slower than revenue',
      format('Revenue %s while operating expenses %s. They now take %s%% of revenue.',
             in_words(b.revenue_growth), in_words(b.opex_growth), b.opex_ratio)),
    ('cash_up_earnings_down', 'neutral',
      b.operating_cash_flow > b.prev_ocf AND b.net_income < b.prev_ni,
      'Cash flow improved despite lower net income',
      format('Operating cash flow %s while net income %s.', in_words(b.ocf_growth), in_words(b.net_income_growth))),
    ('cash_down_earnings_up', 'caution',
      b.operating_cash_flow < b.prev_ocf AND b.net_income > b.prev_ni,
      'Net income rose but operating cash flow fell',
      format('Net income %s while operating cash flow %s.', in_words(b.net_income_growth), in_words(b.ocf_growth))),
    ('growth_decelerated', 'caution',
      b.prior_revenue_growth - b.revenue_growth >= 2 AND b.revenue_growth > 0,
      'Revenue growth slowed',
      format('Year-over-year growth went from %s%% to %s%%.', b.prior_revenue_growth, b.revenue_growth)),
    ('growth_accelerated', 'positive',
      b.revenue_growth - b.prior_revenue_growth >= 2 AND b.revenue_growth > 0,
      'Revenue growth accelerated',
      format('Year-over-year growth went from %s%% to %s%%.', b.prior_revenue_growth, b.revenue_growth)),
    ('revenue_declined', 'negative',
      b.revenue < b.prev_revenue,
      'Revenue declined',
      format('Revenue %s against the prior year.', in_words(b.revenue_growth))),
    ('profit_diverged_from_operations', 'neutral',
      abs(b.net_income_growth - b.operating_income_growth) >= 10,
      'Net income and operating income moved apart',
      format('Net income %s while operating income %s. The gap comes from items below operating income, such as investments, interest and tax.',
             in_words(b.net_income_growth), in_words(b.operating_income_growth))),
    ('operating_income_fell', 'negative',
      b.operating_income_growth <= -10,
      'Operating income fell sharply',
      format('Operating income %s. Operating margin moved %s pp to %s%%.',
             in_words(b.operating_income_growth), b.operating_margin_change, b.operating_margin)),
    ('capex_step_up', 'neutral',
      b.capex_intensity - b.prev_capex_intensity >= 1,
      'Capital spending took a larger share of revenue',
      format('Capital expenditures rose from %s%% to %s%% of revenue; free cash flow margin was %s%%.',
             b.prev_capex_intensity, b.capex_intensity, b.fcf_margin))
) AS r(rule_code, tone, fired, headline, evidence)
WHERE r.fired;      -- NULL (insufficient data) never fires
