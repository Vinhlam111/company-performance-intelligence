-- =============================================================================
-- 003_views.sql  |  The analytical layer. All business metrics are defined HERE,
-- once, in SQL. The API and dashboard only select from these views.
--
--   v_current_facts           latest-filed value per metric and period, EPS split-adjusted
--   v_quarterly_facts         true standalone quarters (Q4 and cash-flow quarters derived)
--   v_annual_financials       one row per company and fiscal year
--   v_quarterly_financials    one row per company and fiscal quarter
--   v_annual_performance      margins + year-over-year
--   v_quarterly_performance   margins + QoQ, YoY, trailing-12-month, rolling averages
--   v_peer_ranking            like-for-like rank on calendar-aligned TTM figures
--   v_business_insights       rule-based findings, each with its evidence
-- =============================================================================
SET search_path = bi;

CREATE FUNCTION pct_change(cur NUMERIC, prev NUMERIC) RETURNS NUMERIC
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    -- Growth from a zero or negative base is not meaningful, so return NULL.
    SELECT CASE WHEN prev > 0 THEN round((cur - prev) / prev * 100, 2) END
$$;
CREATE FUNCTION pct_of(part NUMERIC, whole NUMERIC) RETURNS NUMERIC
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT round(part / NULLIF(whole, 0) * 100, 2)
$$;

CREATE FUNCTION in_words(pct NUMERIC) RETURNS TEXT
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE WHEN pct > 0 THEN 'rose ' || pct || '%' WHEN pct < 0 THEN 'fell ' || abs(pct) || '%'
                WHEN pct = 0 THEN 'was flat' ELSE 'has no comparable base' END
$$;

-- -----------------------------------------------------------------------------
-- One value per metric and period: the most recently FILED one, so restatements win.
-- EPS is restated here for splits that happened after the filing was made.
-- -----------------------------------------------------------------------------
CREATE VIEW v_current_facts AS
WITH ranked AS (
    SELECT o.*, f.filed_date, f.form_type, f.accession_number, f.document_url,
           ROW_NUMBER() OVER (PARTITION BY o.period_id, o.metric_id
                              ORDER BY f.filed_date DESC, f.accession_number DESC) AS recency
    FROM financial_observations o
    INNER JOIN filings f ON f.filing_id = o.filing_id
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

-- -----------------------------------------------------------------------------
-- Standalone quarters. Two gaps in SEC data are closed with LAG, not guesswork:
--   * 10-Ks give no fourth quarter     -> Q4 = full year - nine months
--   * cash flow is only reported YTD   -> Q2 = 6M - 3M, Q3 = 9M - 6M
-- A directly reported quarter always wins. If the preceding cumulative figure is
-- absent the result stays NULL. EPS is not additive, so Q4 EPS is never derived.
-- -----------------------------------------------------------------------------
CREATE VIEW v_quarterly_facts AS
WITH cumulative AS (
    SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter, start_date, end_date, value,
           LAG(value)          OVER w AS prev_value,
           LAG(fiscal_quarter) OVER w AS prev_quarter,
           LAG(end_date)       OVER w AS prev_end
    FROM v_current_facts
    WHERE is_additive
      AND (period_type IN ('ytd', 'annual') OR (period_type = 'quarter' AND fiscal_quarter = 1))
    WINDOW w AS (PARTITION BY company_id, metric_code, fiscal_year ORDER BY fiscal_quarter)
), derived AS (
    SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter,
           prev_end + 1 AS start_date, end_date, value - prev_value AS value
    FROM cumulative
    WHERE prev_quarter = fiscal_quarter - 1
), reported AS (
    SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter, start_date, end_date, value
    FROM v_current_facts WHERE period_type = 'quarter'
)
SELECT company_id, ticker, metric_code, fiscal_year, fiscal_quarter,
       COALESCE(r.start_date, d.start_date) AS start_date,
       COALESCE(r.end_date, d.end_date)     AS end_date,
       COALESCE(r.value, d.value)           AS value,
       r.value IS NULL                      AS is_derived
FROM reported r
FULL OUTER JOIN derived d USING (company_id, ticker, metric_code, fiscal_year, fiscal_quarter);

-- -----------------------------------------------------------------------------
-- Wide, statement-shaped views. The FILTER pivot leaves absent metrics NULL.
-- Fallback formulas are accounting identities; *_is_calculated flags their use.
-- -----------------------------------------------------------------------------
CREATE VIEW v_annual_financials AS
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
       COALESCE(total_liabilities_r, total_assets - total_equity - COALESCE(redeemable_nci, 0)) AS total_liabilities,
       total_equity, cash_and_equivalents, operating_cash_flow, capital_expenditures,
       operating_cash_flow - capital_expenditures AS free_cash_flow,
       gross_profit_r       IS NULL AS gross_profit_is_calculated,
       operating_expenses_r IS NULL AS operating_expenses_is_calculated,
       total_liabilities_r  IS NULL AS total_liabilities_is_calculated
FROM pivot;

CREATE VIEW v_quarterly_financials AS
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
       COALESCE(total_liabilities_r, total_assets - total_equity - COALESCE(redeemable_nci, 0)) AS total_liabilities,
       total_equity, cash_and_equivalents, operating_cash_flow, capital_expenditures,
       operating_cash_flow - capital_expenditures AS free_cash_flow,
       is_derived
FROM pivot;

-- -----------------------------------------------------------------------------
-- Annual performance. The year-gap guard stops LAG silently comparing FY2024
-- with FY2022 if FY2023 were ever missing.
-- -----------------------------------------------------------------------------
CREATE VIEW v_annual_performance AS
WITH lagged AS (
    SELECT a.*,
        fiscal_year - LAG(fiscal_year) OVER w = 1 AS has_prior,
        LAG(revenue) OVER w AS p_revenue,               LAG(gross_profit) OVER w AS p_gross_profit,
        LAG(operating_expenses) OVER w AS p_opex,       LAG(operating_income) OVER w AS p_operating_income,
        LAG(net_income) OVER w AS p_net_income,         LAG(operating_cash_flow) OVER w AS p_ocf,
        LAG(eps_diluted) OVER w AS p_eps
    FROM v_annual_financials a
    WINDOW w AS (PARTITION BY company_id ORDER BY fiscal_year)
), measured AS (
    SELECT l.*,
        pct_of(gross_profit, revenue)         AS gross_margin,
        pct_of(operating_income, revenue)     AS operating_margin,
        pct_of(net_income, revenue)           AS net_margin,
        pct_of(operating_expenses, revenue)   AS opex_ratio,
        pct_of(operating_cash_flow, revenue)  AS ocf_margin,
        pct_of(free_cash_flow, revenue)       AS fcf_margin,
        pct_of(capital_expenditures, revenue) AS capex_intensity,
        CASE WHEN has_prior THEN pct_change(revenue, p_revenue) END                   AS revenue_growth,
        CASE WHEN has_prior THEN pct_change(gross_profit, p_gross_profit) END         AS gross_profit_growth,
        CASE WHEN has_prior THEN pct_change(operating_expenses, p_opex) END           AS opex_growth,
        CASE WHEN has_prior THEN pct_change(operating_income, p_operating_income) END AS operating_income_growth,
        CASE WHEN has_prior THEN pct_change(net_income, p_net_income) END             AS net_income_growth,
        CASE WHEN has_prior THEN pct_change(operating_cash_flow, p_ocf) END           AS ocf_growth,
        CASE WHEN has_prior THEN pct_change(eps_diluted, p_eps) END                   AS eps_growth
    FROM lagged l
)
SELECT company_id, ticker, fiscal_year, start_date, end_date,
    revenue, cost_of_revenue, gross_profit, operating_expenses, operating_income, net_income,
    round(eps_basic, 2) AS eps_basic, round(eps_diluted, 2) AS eps_diluted,
    total_assets, total_liabilities, total_equity, cash_and_equivalents,
    operating_cash_flow, capital_expenditures, free_cash_flow,
    gross_margin, operating_margin, net_margin, opex_ratio, ocf_margin, fcf_margin, capex_intensity,
    revenue_growth, gross_profit_growth, opex_growth, operating_income_growth, net_income_growth,
    ocf_growth, eps_growth,
    -- margin movements in percentage points
    CASE WHEN has_prior THEN operating_margin - pct_of(p_operating_income, p_revenue) END AS operating_margin_change,
    CASE WHEN has_prior THEN gross_margin     - pct_of(p_gross_profit, p_revenue) END     AS gross_margin_change,
    CASE WHEN has_prior THEN net_margin       - pct_of(p_net_income, p_revenue) END       AS net_margin_change,
    CASE WHEN has_prior THEN LAG(revenue_growth) OVER w END                               AS prior_revenue_growth,
    gross_profit_is_calculated, operating_expenses_is_calculated, total_liabilities_is_calculated
FROM measured
WINDOW w AS (PARTITION BY company_id ORDER BY fiscal_year);

-- -----------------------------------------------------------------------------
-- Quarterly performance. q_index is a gapless quarter counter: every LAG and
-- every 4-row window is accepted only if the counter proves the quarters adjoin.
-- -----------------------------------------------------------------------------
CREATE VIEW v_quarterly_performance AS
WITH indexed AS (
    SELECT q.*, fiscal_year * 4 + fiscal_quarter AS q_index FROM v_quarterly_financials q
), windowed AS (
    SELECT i.*,
        q_index - LAG(q_index, 1) OVER w = 1 AS has_prev_q,
        q_index - LAG(q_index, 4) OVER w = 4 AS has_prev_y,
        q_index - LAG(q_index, 3) OVER w = 3 AS has_ttm,
        LAG(revenue, 1) OVER w AS q1_revenue,                LAG(revenue, 4) OVER w AS q4_revenue,
        LAG(net_income, 1) OVER w AS q1_net_income,          LAG(net_income, 4) OVER w AS q4_net_income,
        LAG(operating_income, 4) OVER w AS q4_operating_income,
        LAG(gross_profit, 4) OVER w AS q4_gross_profit,
        LAG(operating_expenses, 4) OVER w AS q4_opex,        LAG(operating_cash_flow, 4) OVER w AS q4_ocf,
        sum(revenue)              OVER t AS s_revenue,  count(revenue)              OVER t AS n_revenue,
        sum(gross_profit)         OVER t AS s_gp,       count(gross_profit)         OVER t AS n_gp,
        sum(operating_expenses)   OVER t AS s_opex,     count(operating_expenses)   OVER t AS n_opex,
        sum(operating_income)     OVER t AS s_oi,       count(operating_income)     OVER t AS n_oi,
        sum(net_income)           OVER t AS s_ni,       count(net_income)           OVER t AS n_ni,
        sum(operating_cash_flow)  OVER t AS s_ocf,      count(operating_cash_flow)  OVER t AS n_ocf,
        sum(capital_expenditures) OVER t AS s_capex,    count(capital_expenditures) OVER t AS n_capex,
        -- running total inside the fiscal year
        sum(revenue) OVER (PARTITION BY company_id, fiscal_year ORDER BY fiscal_quarter) AS revenue_ytd
    FROM indexed i
    WINDOW w AS (PARTITION BY company_id ORDER BY q_index),
           t AS (PARTITION BY company_id ORDER BY q_index ROWS BETWEEN 3 PRECEDING AND CURRENT ROW)
), ttm AS (
    SELECT w.*,
        CASE WHEN has_ttm AND n_revenue = 4 THEN s_revenue END AS ttm_revenue,
        CASE WHEN has_ttm AND n_gp      = 4 THEN s_gp    END AS ttm_gross_profit,
        CASE WHEN has_ttm AND n_opex    = 4 THEN s_opex  END AS ttm_operating_expenses,
        CASE WHEN has_ttm AND n_oi      = 4 THEN s_oi    END AS ttm_operating_income,
        CASE WHEN has_ttm AND n_ni      = 4 THEN s_ni    END AS ttm_net_income,
        CASE WHEN has_ttm AND n_ocf     = 4 THEN s_ocf   END AS ttm_operating_cash_flow,
        CASE WHEN has_ttm AND n_capex   = 4 THEN s_capex END AS ttm_capital_expenditures
    FROM windowed w
)
SELECT company_id, ticker, fiscal_year, fiscal_quarter, start_date, end_date, calendar_year, calendar_quarter,
    revenue, cost_of_revenue, gross_profit, operating_expenses, operating_income, net_income,
    round(eps_basic, 2) AS eps_basic, round(eps_diluted, 2) AS eps_diluted,
    total_assets, total_liabilities, total_equity, cash_and_equivalents,
    operating_cash_flow, capital_expenditures, free_cash_flow, is_derived, revenue_ytd,
    pct_of(gross_profit, revenue)         AS gross_margin,
    pct_of(operating_income, revenue)     AS operating_margin,
    pct_of(net_income, revenue)           AS net_margin,
    pct_of(operating_expenses, revenue)   AS opex_ratio,
    pct_of(operating_cash_flow, revenue)  AS ocf_margin,
    pct_of(free_cash_flow, revenue)       AS fcf_margin,
    pct_of(capital_expenditures, revenue) AS capex_intensity,
    CASE WHEN has_prev_q THEN pct_change(revenue, q1_revenue) END                   AS revenue_growth_qoq,
    CASE WHEN has_prev_q THEN pct_change(net_income, q1_net_income) END             AS net_income_growth_qoq,
    CASE WHEN has_prev_y THEN pct_change(revenue, q4_revenue) END                   AS revenue_growth,
    CASE WHEN has_prev_y THEN pct_change(gross_profit, q4_gross_profit) END         AS gross_profit_growth,
    CASE WHEN has_prev_y THEN pct_change(operating_expenses, q4_opex) END           AS opex_growth,
    CASE WHEN has_prev_y THEN pct_change(operating_income, q4_operating_income) END AS operating_income_growth,
    CASE WHEN has_prev_y THEN pct_change(net_income, q4_net_income) END             AS net_income_growth,
    CASE WHEN has_prev_y THEN pct_change(operating_cash_flow, q4_ocf) END           AS ocf_growth,
    CASE WHEN has_prev_y THEN pct_of(operating_income, revenue) - pct_of(q4_operating_income, q4_revenue) END AS operating_margin_change,
    CASE WHEN has_prev_y THEN pct_of(gross_profit, revenue) - pct_of(q4_gross_profit, q4_revenue) END         AS gross_margin_change,
    CASE WHEN has_prev_y THEN pct_of(net_income, revenue) - pct_of(q4_net_income, q4_revenue) END             AS net_margin_change,
    -- 4-quarter rolling average removes seasonality
    round(ttm_revenue / 4, 0) AS revenue_rolling_avg_4q,
    ttm_revenue, ttm_gross_profit, ttm_operating_expenses, ttm_operating_income, ttm_net_income,
    ttm_operating_cash_flow, ttm_capital_expenditures,
    pct_of(ttm_gross_profit, ttm_revenue)         AS ttm_gross_margin,
    pct_of(ttm_operating_income, ttm_revenue)     AS ttm_operating_margin,
    pct_of(ttm_net_income, ttm_revenue)           AS ttm_net_margin,
    pct_of(ttm_operating_expenses, ttm_revenue)   AS ttm_opex_ratio,
    pct_of(ttm_operating_cash_flow, ttm_revenue)  AS ttm_ocf_margin,
    pct_of(ttm_operating_cash_flow - ttm_capital_expenditures, ttm_revenue) AS ttm_fcf_margin,
    CASE WHEN q_index - LAG(q_index, 4) OVER (PARTITION BY company_id ORDER BY q_index) = 4
         THEN pct_change(ttm_revenue, LAG(ttm_revenue, 4) OVER (PARTITION BY company_id ORDER BY q_index))
    END AS ttm_revenue_growth
FROM ttm;

-- -----------------------------------------------------------------------------
-- Like-for-like ranking. Ranks trailing-12-month figures in the same calendar
-- quarter, so an April-June quarter is never compared with an October-December one.
-- -----------------------------------------------------------------------------
CREATE VIEW v_peer_ranking AS
WITH coverage AS (
    SELECT q.*, count(*) OVER (PARTITION BY calendar_year, calendar_quarter) AS peers
    FROM v_quarterly_performance q
    WHERE ttm_revenue_growth IS NOT NULL
)
SELECT ticker, calendar_year, calendar_quarter, fiscal_year, fiscal_quarter, end_date, peers,
    ttm_revenue, ttm_revenue_growth, ttm_gross_margin, ttm_operating_margin, ttm_net_margin, ttm_fcf_margin,
    RANK()       OVER (g ORDER BY ttm_revenue DESC)          AS revenue_rank,
    DENSE_RANK() OVER (g ORDER BY ttm_revenue_growth DESC)   AS growth_rank,
    DENSE_RANK() OVER (g ORDER BY ttm_operating_margin DESC) AS operating_margin_rank,
    DENSE_RANK() OVER (g ORDER BY ttm_fcf_margin DESC NULLS LAST) AS fcf_margin_rank
FROM coverage
WINDOW g AS (PARTITION BY calendar_year, calendar_quarter);

-- -----------------------------------------------------------------------------
-- Business insights. Each rule is a predicate over measured values, and its text
-- quotes only those values. Rules describe WHAT happened, never WHY: the filings'
-- numbers cannot support causal claims.
-- Materiality thresholds: 0.5 pp for margins, 2 pp for growth gaps,
-- 1 pp for capital intensity, 10 pp for net income against operating income.
-- -----------------------------------------------------------------------------
CREATE VIEW v_business_insights AS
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
    ('capex_step_up', 'neutral',
      b.capex_intensity - b.prev_capex_intensity >= 1,
      'Capital spending took a larger share of revenue',
      format('Capital expenditures rose from %s%% to %s%% of revenue; free cash flow margin was %s%%.',
             b.prev_capex_intensity, b.capex_intensity, b.fcf_margin))
) AS r(rule_code, tone, fired, headline, evidence)
WHERE r.fired;      -- NULL (insufficient data) never fires
