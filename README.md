# Agent-Ready Metrics Starter

A small, copy-pasteable kit for putting one agreed set of metric definitions
between your company data and AI assistants such as Claude, ChatGPT, Copilot,
or any MCP client, so the chat answer and the board pack show the same number.

Maintained by [CleverPilot](https://cleverpilot.io). MIT licensed.

## The problem

Connecting an AI assistant straight to raw ERP, CRM, or billing tables feels
fast, but the model has to guess what your business means by "revenue",
"active customer", or "churn" from table and column names.

- **Systems disagree.** Billing (Stripe) sees gross charges at payment time.
  The ERP books recognized revenue net of credit notes by posting period.
  The CRM holds closed-won contract value, often in another currency and on
  another date. All three answers can be defensible, and only one is the one
  finance signed off.
- **Agents multiply drift.** Every new user and every new agent writes its own
  version of the query, so the same question returns different numbers.
- **Connectors see one system.** A ledger connector such as the QuickBooks
  plugin answers questions about the ledger. It cannot reconcile the ledger
  against Stripe payouts or CRM pipeline.
- **A certified badge is not a tie-out.** Approving a query's logic does not
  prove the underlying data is complete, current, or reconciled.

The fix is a thin semantic layer: certified metric contracts, certified SQL
views that apply those contracts, database permissions that keep the agent
inside those views, and guardrail rules that make the agent refuse and ask
when a metric is undefined.

## What's inside

| File | What it gives you |
| --- | --- |
| [`semantic-layer/metrics.yaml`](semantic-layer/metrics.yaml) | Metric contracts for Net Revenue, Gross Margin, Active Customers, MRR, Customer Churn Rate, and Cash Conversion: owner, definition, grain, source of truth, date basis, timezone, currency rule, inclusions, exclusions, allowed dimensions, access, version, and agent rules. |
| [`sql/certified_views.sql`](sql/certified_views.sql) | Certified views that apply those rules in SQL, each with its grain, timezone, currency, and exclusions stated, plus an FX gap check and row-level access patterns. |
| [`mcp-guardrails/claude-system-rules.md`](mcp-guardrails/claude-system-rules.md) | Guardrail system prompt and allowed-view table for Claude, ChatGPT, or MCP clients, with example refusals and a connection setup checklist. |
| [`checklists/ai-bi-readiness-audit.md`](checklists/ai-bi-readiness-audit.md) | A 15-point pass/fail audit across definitions, access, data quality, agent behavior, audit, and drift, plus a known-answer test template. |
| [`LICENSE`](LICENSE) | MIT. |

## Quick start

1. **Pick your first metrics.** Start with the handful leadership quotes every
   month. Edit `semantic-layer/metrics.yaml`: set the reporting currency,
   timezone, and fiscal year, then adjust each definition with its owner.
   Keep a metric as `status: draft` until the owner signs it off.
2. **Build the staging tables.** Load ERP, CRM, and billing data into the
   `staging` tables listed at the top of `sql/certified_views.sql`. Map
   your column names to the ones in the file.
3. **Create the certified views.** Run `sql/certified_views.sql` in your
   warehouse. It is written for PostgreSQL, with notes for BigQuery,
   Snowflake, and SQL Server.
4. **Reconcile.** For each metric, compare the certified view with the report
   finance already trusts for one closed month. Explain every gap, then set
   `status: certified` and fill in `last_reconciled`.
5. **Lock down access.** Give the AI a read-only role with SELECT on the
   `certified` schema only, and enforce row-level access in the database.
6. **Add the guardrails.** Paste the system rules from
   `mcp-guardrails/claude-system-rules.md` into the assistant's instructions,
   and make `metrics.yaml` available to it.
7. **Run the audit.** Complete `checklists/ai-bi-readiness-audit.md` and the
   known-answer tests before launch, and again after every definition change.

## Design choices

- **Refuse and ask beats a confident guess.** If a metric is undefined or
  ambiguous, the agent says so and offers the certified options.
- **Draft means not quotable.** Cash Conversion ships as `draft` on purpose,
  because teams differ on whether cash collected is gross or net of processor
  fees and tax. Certify it once your owner decides.
- **Missing data must surface.** A missing FX rate leaves amounts NULL, and
  SUM skips NULLs, so `certified.v_fx_gaps` exists to catch silent
  understatement before a figure is quoted.
- **Prompts are not permissions.** The guardrail prompt guides behavior; the
  database grants and row-level security are what enforce it.

## Tested

The SQL was run on sample data in DuckDB after removing the PostgreSQL-only
`security_barrier` option, and the results matched hand-calculated figures:
tax lines, drafts, test accounts, fully refunded customers, and loan receipts
were excluded, EUR amounts were converted at the month-end rate, and annual
plans were normalized to monthly. `metrics.yaml` parses as valid YAML.

## Further reading

- [AI Agents on Your Data Warehouse: 12-Point Metric Pre-Flight Checklist](https://cleverpilot.io/insights/semantic-layer-ai-agents-checklist/)
- [Claude Data Certified Queries: What the Badge Proves](https://cleverpilot.io/insights/claude-data-certified-queries-live-sharing/)
- [QuickBooks Online to Claude and ChatGPT: Connector Cutover Guide](https://cleverpilot.io/insights/quickbooks-online-claude-chatgpt-connector-cutover/)
- [Semantic Layer for AI Agents Explained in Plain English](https://cleverpilot.io/insights/semantic-layer-for-ai-agents-plain-english/)
- [Why AI Gives Wrong Numbers on Company Data](https://cleverpilot.io/insights/why-ai-gives-wrong-numbers-on-company-data/)
- [AI Data Readiness Checklist](https://cleverpilot.io/insights/ai-data-readiness-checklist/)

## Contributing

Issues and pull requests that improve definitions, add warehouse dialects, or
add known-answer tests are welcome. Please keep metric changes tied to a
written reason.

## About CleverPilot

[CleverPilot](https://cleverpilot.io) builds one trusted data foundation for AI
and reporting, connecting ERP, CRM, billing, and operations data with agreed
definitions and automated checks. If you want to test it on your own stack,
[start here](https://cleverpilot.io/start/): 15 minutes, bring one number your
systems disagree on.
