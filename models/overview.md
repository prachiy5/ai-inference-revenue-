{% docs __overview__ %}
# Kestrel Cloud: usage-based revenue analytics

Kestrel Cloud (fictional) sells AI inference: serverless models billed per million tokens, and dedicated GPUs
billed per GPU-hour. Customers pay as they go or sign a committed-spend contract.

This project turns raw metering events, CRM accounts, the contract changelog and invoices into:

* **Revenue and ARR** per account and month (`fct_account_monthly_revenue`), with an ARR waterfall
  (`fct_arr_bridge_monthly`) and net / gross revenue retention (`fct_net_revenue_retention`).
* **Billing reconciliation** (`fct_billing_reconciliation`): what we should have billed vs what was invoiced,
  split into late-arriving usage and billing-system errors.
* **GPU unit economics** (`fct_gpu_unit_economics`).
* **Data quality audit** (`audit_usage_quarantine`, `audit_pipeline_health_daily`): nothing is dropped silently.

Layers: `staging` (type, clean, de-duplicate) → `intermediate` (validate, price as-of, contract windows, billing rules)
→ `marts` (core, finance, product, audit). Metrics are defined in the semantic layer under `models/semantic/`.
{% enddocs %}
