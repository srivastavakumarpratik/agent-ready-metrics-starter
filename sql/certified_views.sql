-- certified_views.sql
-- Certified views for AI agents and BI.
--
-- Rule: AI agents and dashboards read ONLY from the certified schema.
-- Raw ERP, CRM, and billing tables stay out of reach of the agent.
--
-- Dialect: written in portable SQL (tested on PostgreSQL). Notes for
-- other warehouses are marked with "DIALECT:".
--
-- Every view states, in its header comment:
--   GRAIN      what one row represents
--   TIMEZONE   the timezone periods are cut in
--   CURRENCY   the currency amounts are expressed in
--   EXCLUDES   rows removed before any metric is computed
--
-- Expected staging tables (build these in your own pipeline; names are examples):
--   staging.invoice_lines        posted invoice and credit note lines from the ERP
--   staging.customers            customer master with canonical_customer_id
--   staging.fx_month_end_rates   finance-published month-end rates
--   staging.subscriptions_eom    month-end snapshot of subscription state
--   staging.cash_receipts        customer receipts matched in the ERP or bank
--   staging.user_entity_access   which user may see which entity and region
--
-- Adjust the reporting timezone and currency to match semantic-layer/metrics.yaml.

CREATE SCHEMA IF NOT EXISTS certified;

-- ---------------------------------------------------------------------------
-- Helper: convert a timestamp to the reporting timezone before cutting periods.
-- Set REPORTING_TZ once. Example below uses UTC.
-- DIALECT: PostgreSQL shown. BigQuery: DATETIME(ts, 'UTC').
--          Snowflake: CONVERT_TIMEZONE('UTC', ts). SQL Server: ts AT TIME ZONE 'UTC'.
-- ---------------------------------------------------------------------------

-- ===========================================================================
-- certified.v_net_revenue
-- Metric:  net_revenue
-- GRAIN:   one row per invoice line per posting period
-- TIMEZONE: posting_date is stored in the reporting timezone
-- CURRENCY: net_amount_reporting is in the reporting currency
-- EXCLUDES: tax lines, intercompany, draft/void/cancelled, test accounts
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_net_revenue AS
SELECT
    l.invoice_line_id,
    l.invoice_id,
    l.document_type,                                   -- 'invoice' | 'credit_note' | 'refund'
    c.canonical_customer_id,
    l.entity_id,
    l.region,
    l.product_line,
    c.customer_segment,
    (l.posting_ts AT TIME ZONE 'UTC')::date              AS posting_date,
    date_trunc('month', (l.posting_ts AT TIME ZONE 'UTC'))::date AS posting_month,
    l.currency_original,
    -- Credit notes and refunds must arrive as negative amounts.
    l.net_amount_original,
    CASE
        WHEN l.currency_original = fx.reporting_currency THEN l.net_amount_original
        ELSE l.net_amount_original * fx.month_end_rate
    END                                                 AS net_amount_reporting,
    fx.reporting_currency
FROM staging.invoice_lines l
JOIN staging.customers c
  ON c.customer_id = l.customer_id
LEFT JOIN staging.fx_month_end_rates fx
  ON fx.currency_original = l.currency_original
 AND fx.rate_month = date_trunc('month', (l.posting_ts AT TIME ZONE 'UTC'))::date
WHERE l.status = 'posted'
  AND l.document_type IN ('invoice', 'credit_note', 'refund')
  AND COALESCE(l.is_tax_line, FALSE) = FALSE
  AND COALESCE(l.is_intercompany, FALSE) = FALSE
  AND COALESCE(c.is_test_account, FALSE) = FALSE
  AND COALESCE(c.is_internal_account, FALSE) = FALSE;

-- Data check: a missing FX rate leaves net_amount_reporting NULL, and SUM skips
-- NULLs, so revenue would be silently understated. Run certified.v_fx_gaps
-- (below) after each load and block the agent if it returns rows.

-- ===========================================================================
-- certified.v_gross_margin
-- Metric:  gross_margin
-- GRAIN:   one row per posting month per entity per product_line
-- TIMEZONE / CURRENCY: inherited from v_net_revenue and the cost lines
-- EXCLUDES: operating expenses below gross profit, intercompany costs
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_gross_margin AS
WITH revenue AS (
    SELECT posting_month, entity_id, product_line,
           SUM(net_amount_reporting) AS net_revenue
    FROM certified.v_net_revenue
    GROUP BY posting_month, entity_id, product_line
),
costs AS (
    SELECT
        date_trunc('month', (k.posting_ts AT TIME ZONE 'UTC'))::date AS posting_month,
        k.entity_id,
        k.product_line,
        SUM(
            CASE WHEN k.currency_original = fx.reporting_currency THEN k.amount_original
                 ELSE k.amount_original * fx.month_end_rate END
        ) AS cogs
    FROM staging.cost_lines k
    LEFT JOIN staging.fx_month_end_rates fx
      ON fx.currency_original = k.currency_original
     AND fx.rate_month = date_trunc('month', (k.posting_ts AT TIME ZONE 'UTC'))::date
    WHERE k.status = 'posted'
      AND k.cost_category = 'cost_of_sales'
      AND COALESCE(k.is_intercompany, FALSE) = FALSE
    GROUP BY 1, 2, 3
)
SELECT
    COALESCE(r.posting_month, c.posting_month) AS posting_month,
    COALESCE(r.entity_id, c.entity_id)         AS entity_id,
    COALESCE(r.product_line, c.product_line)   AS product_line,
    COALESCE(r.net_revenue, 0)                 AS net_revenue,
    COALESCE(c.cogs, 0)                        AS cogs,
    COALESCE(r.net_revenue, 0) - COALESCE(c.cogs, 0) AS gross_profit,
    (COALESCE(r.net_revenue, 0) - COALESCE(c.cogs, 0))
        / NULLIF(r.net_revenue, 0)             AS gross_margin
FROM revenue r
FULL OUTER JOIN costs c
  ON  c.posting_month = r.posting_month
  AND c.entity_id     = r.entity_id
  AND c.product_line  = r.product_line;

-- ===========================================================================
-- certified.v_active_customers
-- Metric:  active_customers
-- GRAIN:   one row per canonical customer per invoice in v_net_revenue
-- WINDOW:  trailing 90 days ending on the as-of date (apply at query time)
-- EXCLUDES: invoices fully refunded or credited (net invoice amount <= 0),
--           test/internal accounts (already removed upstream)
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_active_customers AS
WITH invoice_net AS (
    SELECT
        canonical_customer_id,
        invoice_id,
        entity_id,
        region,
        customer_segment,
        MIN(posting_date)        AS posting_date,
        SUM(net_amount_reporting) AS invoice_net_amount
    FROM certified.v_net_revenue
    GROUP BY canonical_customer_id, invoice_id, entity_id, region, customer_segment
)
SELECT
    canonical_customer_id,
    invoice_id,
    entity_id,
    region,
    customer_segment,
    posting_date
FROM invoice_net
WHERE invoice_net_amount > 0;

-- Example query for the agent (as-of date passed in, never "today" guessed):
-- SELECT COUNT(DISTINCT canonical_customer_id) AS active_customers
-- FROM certified.v_active_customers
-- WHERE posting_date >  DATE '2026-11-30' - INTERVAL '90 days'
--   AND posting_date <= DATE '2026-11-30';

-- ===========================================================================
-- certified.v_mrr_monthly
-- Metric:  mrr (and arr = mrr * 12)
-- GRAIN:   one row per subscription per month-end snapshot
-- TIMEZONE: snapshot_month is the month end in the reporting timezone
-- CURRENCY: monthly_amount_reporting is in the reporting currency
-- EXCLUDES: trials, paused, cancelled, one-off fees, usage, tax, test accounts
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_mrr_monthly AS
SELECT
    s.snapshot_month,
    s.subscription_id,
    c.canonical_customer_id,
    s.plan,
    s.region,
    c.customer_segment,
    s.billing_interval,                                -- 'month' | 'quarter' | 'year'
    s.currency_original,
    CASE s.billing_interval
        WHEN 'month'   THEN s.recurring_amount_original
        WHEN 'quarter' THEN s.recurring_amount_original / 3.0
        WHEN 'year'    THEN s.recurring_amount_original / 12.0
    END
    * CASE WHEN s.currency_original = fx.reporting_currency THEN 1
           ELSE fx.month_end_rate END                  AS monthly_amount_reporting,
    fx.reporting_currency
FROM staging.subscriptions_eom s
JOIN staging.customers c
  ON c.customer_id = s.customer_id
LEFT JOIN staging.fx_month_end_rates fx
  ON fx.currency_original = s.currency_original
 AND fx.rate_month = s.snapshot_month
WHERE s.status = 'active'
  AND COALESCE(s.is_trial, FALSE) = FALSE
  AND COALESCE(c.is_test_account, FALSE) = FALSE
  AND s.billing_interval IN ('month', 'quarter', 'year');

-- ===========================================================================
-- certified.v_customer_churn_monthly
-- Metric:  customer_churn_rate (logo churn)
-- GRAIN:   one row per month
-- EXCLUDES: downgrades that stay active, trials that never converted, test accounts
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_customer_churn_monthly AS
WITH months AS (
    SELECT DISTINCT snapshot_month FROM staging.subscriptions_eom
),
start_base AS (
    -- customers active at the start of the month = active at the previous month end
    SELECT
        (m.snapshot_month + INTERVAL '1 month')::date AS month,
        COUNT(DISTINCT c.canonical_customer_id)       AS customers_at_start
    FROM months m
    JOIN staging.subscriptions_eom s ON s.snapshot_month = m.snapshot_month
    JOIN staging.customers c ON c.customer_id = s.customer_id
    WHERE s.status = 'active'
      AND COALESCE(s.is_trial, FALSE) = FALSE
      AND COALESCE(c.is_test_account, FALSE) = FALSE
    GROUP BY 1
),
churned AS (
    SELECT
        date_trunc('month', (x.cancellation_effective_ts AT TIME ZONE 'UTC'))::date AS month,
        COUNT(DISTINCT c.canonical_customer_id) AS churned_customers
    FROM staging.subscription_cancellations x
    JOIN staging.customers c ON c.customer_id = x.customer_id
    WHERE COALESCE(x.was_trial, FALSE) = FALSE
      AND COALESCE(c.is_test_account, FALSE) = FALSE
      -- customer has no other active subscription at that month end
      AND NOT EXISTS (
          SELECT 1
          FROM staging.subscriptions_eom s2
          JOIN staging.customers c2 ON c2.customer_id = s2.customer_id
          WHERE c2.canonical_customer_id = c.canonical_customer_id
            AND s2.snapshot_month = date_trunc('month', (x.cancellation_effective_ts AT TIME ZONE 'UTC'))::date
            AND s2.status = 'active'
      )
    GROUP BY 1
)
SELECT
    b.month,
    b.customers_at_start,
    COALESCE(ch.churned_customers, 0) AS churned_customers,
    COALESCE(ch.churned_customers, 0) * 1.0 / NULLIF(b.customers_at_start, 0) AS customer_churn_rate
FROM start_base b
LEFT JOIN churned ch ON ch.month = b.month;

-- ===========================================================================
-- certified.v_cash_conversion
-- Metric:  cash_conversion (ships as DRAFT in metrics.yaml)
-- GRAIN:   one row per month per entity
-- TIMEZONE: receipt_date in the reporting timezone
-- CURRENCY: reporting currency, month-end rate of the receipt month
-- EXCLUDES: loans, funding, owner contributions, intercompany transfers
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_cash_conversion AS
WITH cash AS (
    SELECT
        date_trunc('month', (r.receipt_ts AT TIME ZONE 'UTC'))::date AS period_month,
        r.entity_id,
        SUM(
            (CASE WHEN r.receipt_type = 'customer_refund' THEN -ABS(r.amount_original)
                  ELSE r.amount_original END)
            * CASE WHEN r.currency_original = fx.reporting_currency THEN 1
                   ELSE fx.month_end_rate END
        ) AS cash_collected
    FROM staging.cash_receipts r
    LEFT JOIN staging.fx_month_end_rates fx
      ON fx.currency_original = r.currency_original
     AND fx.rate_month = date_trunc('month', (r.receipt_ts AT TIME ZONE 'UTC'))::date
    WHERE r.receipt_type IN ('customer_payment', 'customer_refund')
      AND COALESCE(r.is_intercompany, FALSE) = FALSE
    GROUP BY 1, 2
),
revenue AS (
    SELECT posting_month AS period_month, entity_id, SUM(net_amount_reporting) AS net_revenue
    FROM certified.v_net_revenue
    GROUP BY 1, 2
)
SELECT
    COALESCE(c.period_month, r.period_month) AS period_month,
    COALESCE(c.entity_id, r.entity_id)       AS entity_id,
    COALESCE(c.cash_collected, 0)            AS cash_collected,
    COALESCE(r.net_revenue, 0)               AS net_revenue,
    COALESCE(c.cash_collected, 0) / NULLIF(r.net_revenue, 0) AS cash_conversion
FROM cash c
FULL OUTER JOIN revenue r
  ON r.period_month = c.period_month
 AND r.entity_id = c.entity_id;

-- ===========================================================================
-- certified.v_fx_gaps
-- GRAIN: one row per certified view, month, and currency with a missing rate
-- EXPECT: 0 rows. Any row means a foreign-currency amount could not be converted.
-- ===========================================================================
CREATE OR REPLACE VIEW certified.v_fx_gaps AS
SELECT 'v_net_revenue' AS certified_view, posting_month AS period_month,
       currency_original, COUNT(*) AS affected_rows
FROM certified.v_net_revenue
WHERE net_amount_reporting IS NULL
GROUP BY posting_month, currency_original
UNION ALL
SELECT 'v_mrr_monthly', snapshot_month, currency_original, COUNT(*)
FROM certified.v_mrr_monthly
WHERE monthly_amount_reporting IS NULL
GROUP BY snapshot_month, currency_original;

-- ===========================================================================
-- Row-level access
-- The agent must run as the end user (or a role mapped to that user), never as
-- a shared admin. Pick the pattern your warehouse supports.
-- ===========================================================================

-- Pattern A: PostgreSQL row-level security on the certified views' base tables,
-- or security-barrier wrapper views filtered by the current user.
-- ALTER TABLE staging.invoice_lines ENABLE ROW LEVEL SECURITY;
-- CREATE POLICY entity_scope ON staging.invoice_lines
--   USING (entity_id IN (
--     SELECT entity_id FROM staging.user_entity_access WHERE db_user = current_user));

-- Pattern B: wrapper views that filter by the session user.
CREATE OR REPLACE VIEW certified.v_net_revenue_scoped
WITH (security_barrier = true) AS
SELECT v.*
FROM certified.v_net_revenue v
WHERE EXISTS (
    SELECT 1 FROM staging.user_entity_access a
    WHERE a.db_user = current_user
      AND a.entity_id = v.entity_id
      AND (a.region = v.region OR a.region = '*')
);

-- Grant the agent role SELECT on certified views only.
-- REVOKE ALL ON SCHEMA staging FROM agent_reader;
-- GRANT USAGE ON SCHEMA certified TO agent_reader;
-- GRANT SELECT ON ALL TABLES IN SCHEMA certified TO agent_reader;
