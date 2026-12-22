# AI and BI readiness audit: 15-point checklist

Use this before you connect Claude, ChatGPT, Copilot, or any MCP client to
company data, and again after every metric definition change.

Score each item **Pass** or **Fail**. Any Fail on items 1 to 9 blocks
launch: those are the items that produce wrong numbers or expose the wrong
data. Items 10 to 15 can launch with a dated fix plan.

| # | Area | Check | Pass / Fail | Owner | Notes |
| --- | --- | --- | --- | --- | --- |
| 1 | Definitions | Every metric leadership quotes has one written definition, grain, and date basis. | | | |
| 2 | Definitions | Each metric names one source of truth, and lists inclusions and exclusions (refunds, credit notes, tax, intercompany, test accounts). | | | |
| 3 | Definitions | Each metric has a named owner who signs off definition changes. | | | |
| 4 | Definitions | Currency conversion and timezone rules are explicit, including which rate applies to closed months. | | | |
| 5 | Definitions | Each certified metric matched the report finance already trusts for at least one closed month, and the date is recorded. | | | |
| 6 | Access | The AI connects through certified views or a semantic layer, not with credentials to raw ERP, CRM, or billing tables. | | | |
| 7 | Access | The AI's database role is read-only and can SELECT only from the certified schema. | | | |
| 8 | Access | Row-level access is enforced in the database and tested with at least two users who should see different data. | | | |
| 9 | Access | Sensitive fields (salaries, payroll, personal data, customer contact details) are not exposed to the AI. | | | |
| 10 | Data quality | Loads are checked for freshness, missing FX rates, duplicates, and broken joins before figures are quoted. | | | |
| 11 | Data quality | Customer and account records are deduplicated to one canonical ID across ERP, CRM, and billing. | | | |
| 12 | Agent behavior | The AI answers only from certified metrics and refuses and asks when a metric is undefined or ambiguous. | | | |
| 13 | Agent behavior | Every answer cites the metric name, version, source of truth, period, and data freshness. | | | |
| 14 | Audit | Every question, compiled query, user, and timestamp is logged and can be reviewed. | | | |
| 15 | Drift | A fixed set of known-answer questions (start with 20 to 30) runs before each release and after each definition change, and the metric owner reviews failures. | | | |

## Known-answer test template

Keep one row per test question. Store expected answers from the trusted
report, not from the AI.

| # | Question | Metric | Period | Filters | Expected answer | Source of expected answer | Last run | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | What was net revenue last closed month? | net_revenue | last closed month | none | | finance P&L | | |
| 2 | What was gross margin by product line last quarter? | gross_margin | last closed quarter | product_line | | finance P&L | | |
| 3 | How many active customers did we have at month end? | active_customers | last month end | none | | finance / RevOps report | | |
| 4 | What was MRR at the end of last month? | mrr | last month end | none | | billing report | | |
| 5 | What was customer churn last month? | customer_churn_rate | last closed month | none | | billing report | | |

## Sign-off

- Metric owner(s): ____________________  Date: __________
- Data owner: ________________________  Date: __________
- AI / IT owner: _____________________  Date: __________
