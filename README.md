# Usage-Based Revenue Analytics for an AI Inference Cloud

[![dbt CI](https://github.com/prachiy5/ai-inference-revenue-dbt/actions/workflows/ci.yml/badge.svg)](https://github.com/prachiy5/ai-inference-revenue-dbt/actions/workflows/ci.yml)
![dbt](https://img.shields.io/badge/dbt_Core-1.12-FF694B?logo=dbt&logoColor=white)
![DuckDB](https://img.shields.io/badge/DuckDB-local_and_free-FFF000?logo=duckdb&logoColor=black)
![Semantic Layer](https://img.shields.io/badge/MetricFlow-semantic_layer-6a4c93)

A dbt project that turns raw GPU and token **metering events** into the numbers a consumption-priced AI company runs on:
**billable revenue, ARR, net revenue retention, GPU gross margin**, and a **billing reconciliation** that catches money
the billing system got wrong.

It runs end to end on a laptop for free (dbt Core + DuckDB), with realistic messy data, 75 data tests, 6 unit tests,
enforced model contracts, a semantic layer, and CI that proves the incremental model handles late-arriving data.

> **Kestrel Cloud is fictional.** All data is simulated by `scripts/generate_data.py`, on purpose full of the problems
> real metering pipelines have.

---

## The business

Kestrel Cloud sells AI inference two ways:

| Product | Billed per | Example |
|---|---|---|
| **Serverless inference** | million input and output tokens | Llama 3.1 70B at $0.88, then $0.60 from June 2026 |
| **Dedicated GPUs** | GPU-hour | H100 at $3.95, then $3.25 from April 2026 |

Customers either **pay as they go** or sign a **committed-spend contract**: a monthly minimum in exchange for a discount.
If they use less than the commit they still pay the minimum (a *true-up*). If they use more, they pay the *overage*.

This is how most AI infrastructure and data platforms charge (GPU clouds, model APIs, warehouses), and it makes
revenue analytics much harder than a subscription business: revenue moves every day, prices change mid-month,
and the meter, the contracts and the invoices live in different systems.

## Business questions it answers

| Question | Model | Answer in the sample data |
|---|---|---|
| What is our ARR, and what moved it this month? | `fct_arr_bridge_monthly` | $15.7M in Nov 2026, up from $4.5M a year earlier |
| Do customers grow after they land? | `fct_net_revenue_retention` | NRR 132%, GRR 85% (trailing 12 months) |
| **Did we bill customers correctly?** | `fct_billing_reconciliation` | $103K under-billed, $54K over-billed (credits owed), $64K of usage arrived after invoicing |
| Which committed customers should we upsell, and which might not renew? | `analyses/commit_utilization.sql` | Ranked list by commit utilization |
| What did the H100 price cut do to GPU margin? | `fct_gpu_unit_economics` | H100 gross margin went from 53% to 43% |
| Is the metering feed healthy today? | `audit_pipeline_health_daily` | Daily duplicates, late events, rejections, with a monitor test |

The reconciliation found **every billing error planted in the data, and nothing else**:

| What went wrong in billing | How the model labels it | Found |
|---|---|---|
| The H100 price cut was applied two months late | `overbilled` | 12 account-months, $43K |
| One customer's overage was never billed for a quarter | `underbilled` | 3 account-months, $81K |
| Two invoices were never generated | `missing_invoice` | 2 account-months, $22K |
| A duplicate invoice was sent and not voided | `duplicate_invoice` | 1 account-month, $10K |
| Usage arrived after the invoice run (3rd of the month) | `late_usage_not_invoiced` | $64K across many months |

## What makes this project different

Most portfolio dbt projects model clean orders and customers. This one deals with what makes real analytics
engineering hard:

1. **Messy, realistic source data.** 156K metering events with duplicate deliveries (same `event_id` twice),
   events that arrive up to 12 days late, three timestamp formats (ISO UTC, local time with an offset, epoch
   milliseconds), model and GPU names spelled several ways, merged duplicate customer accounts, test accounts with an unreliable
   flag, negative meter readings and unknown SKUs. Nothing bad is dropped silently: every rejected event lands in
   `audit_usage_quarantine` with a reason, and a test proves *billed + quarantined = all events*.
2. **Prices and contracts change over time.** Usage is priced **as of the day it happened** (an as-of join on the
   price book's effective dates). The contract changelog becomes validity windows (SCD type 2), with a test that no
   two versions overlap.
3. **Consumption ARR done properly.** ARR = committed ARR (commit x 12) + usage ARR (trailing-3-month overage x 12),
   with a full ARR waterfall (new, expansion, contraction, churn, reactivation) and a test that the bridge balances
   every month.
4. **Revenue assurance.** The reconciliation separates *late data* from *billing system errors*, which tells finance
   whether to fix the pipeline or the billing config.
5. **An incremental model proven correct.** `fct_usage_daily` uses ingestion time, not event date, and rebuilds every
   (account, day, SKU) group that new events touch. CI loads an older extract, builds, loads a newer one with late
   events, runs incrementally, and checks the result equals a full rebuild. A naive `where usage_date > max(usage_date)`
   version fails this check on 114 groups.
6. **A semantic layer.** Metrics (ARR, billable revenue, overage share, revenue per GPU-hour, ARR growth) are defined
   once in MetricFlow. ARR is marked semi-additive, so it is never summed across months.

## Lineage

```mermaid
flowchart LR
  audit_pipeline_health_daily["audit_pipeline_health_daily"]:::audit
  audit_usage_quarantine["audit_usage_quarantine"]:::audit
  billing__contract_changes["billing.contract_changes"]:::src
  billing__invoices["billing.invoices"]:::src
  crm__crm_accounts["crm.crm_accounts"]:::src
  dim_accounts["dim_accounts"]:::core
  fct_account_monthly_revenue["fct_account_monthly_revenue"]:::finance
  fct_arr_bridge_monthly["fct_arr_bridge_monthly"]:::finance
  fct_arr_movements["fct_arr_movements"]:::finance
  fct_billing_reconciliation["fct_billing_reconciliation"]:::finance
  fct_gpu_unit_economics["fct_gpu_unit_economics"]:::product
  fct_net_revenue_retention["fct_net_revenue_retention"]:::finance
  fct_usage_daily["fct_usage_daily"]:::core
  gpu_unit_costs["gpu_unit_costs"]:::seed
  int_account_id_map["int_account_id_map"]:::intermediate
  int_account_monthly_billing["int_account_monthly_billing"]:::intermediate
  int_account_months["int_account_months"]:::intermediate
  int_contract_versions["int_contract_versions"]:::intermediate
  int_usage_events__priced["int_usage_events__priced"]:::intermediate
  int_usage_events__validated["int_usage_events__validated"]:::intermediate
  metering__usage_events["metering.usage_events"]:::src
  price_book["price_book"]:::seed
  sku_aliases["sku_aliases"]:::seed
  snap_crm_accounts["snap_crm_accounts"]:::snap
  stg_billing__contract_changes["stg_billing__contract_changes"]:::staging
  stg_billing__invoices["stg_billing__invoices"]:::staging
  stg_crm__accounts["stg_crm__accounts"]:::staging
  stg_metering__usage_events["stg_metering__usage_events"]:::staging
  fct_account_monthly_revenue --> dim_accounts
  fct_account_monthly_revenue --> fct_arr_bridge_monthly
  fct_account_monthly_revenue --> fct_arr_movements
  fct_account_monthly_revenue --> fct_net_revenue_retention
  fct_arr_movements --> fct_arr_bridge_monthly
  fct_usage_daily --> dim_accounts
  fct_usage_daily --> fct_gpu_unit_economics
  int_account_id_map --> fct_billing_reconciliation
  int_account_id_map --> int_contract_versions
  int_account_id_map --> int_usage_events__validated
  int_account_monthly_billing --> fct_account_monthly_revenue
  int_account_monthly_billing --> fct_billing_reconciliation
  int_account_months --> int_account_monthly_billing
  int_contract_versions --> int_account_monthly_billing
  int_contract_versions --> int_account_months
  int_usage_events__priced --> fct_usage_daily
  int_usage_events__priced --> int_account_monthly_billing
  int_usage_events__priced --> int_account_months
  int_usage_events__validated --> audit_pipeline_health_daily
  int_usage_events__validated --> audit_usage_quarantine
  int_usage_events__validated --> int_usage_events__priced
  stg_billing__contract_changes --> int_contract_versions
  stg_billing__invoices --> fct_billing_reconciliation
  stg_crm__accounts --> dim_accounts
  stg_crm__accounts --> fct_account_monthly_revenue
  stg_crm__accounts --> int_account_id_map
  stg_crm__accounts --> int_usage_events__validated
  stg_metering__usage_events --> int_usage_events__validated
  gpu_unit_costs --> fct_gpu_unit_economics
  price_book --> int_usage_events__priced
  sku_aliases --> int_usage_events__validated
  billing__contract_changes --> stg_billing__contract_changes
  billing__invoices --> stg_billing__invoices
  crm__crm_accounts --> stg_crm__accounts
  crm__crm_accounts --> snap_crm_accounts
  metering__usage_events --> stg_metering__usage_events
  classDef src fill:#f6d5b0,stroke:#b5651d,color:#222
  classDef seed fill:#e8e1f5,stroke:#6a4c93,color:#222
  classDef snap fill:#eeeeee,stroke:#777,color:#222
  classDef staging fill:#d6ecff,stroke:#2b6cb0,color:#222
  classDef intermediate fill:#c6efce,stroke:#2f855a,color:#222
  classDef core fill:#ffe9a8,stroke:#b7791f,color:#222
  classDef finance fill:#ffd1d1,stroke:#c53030,color:#222
  classDef product fill:#ffd1d1,stroke:#c53030,color:#222
  classDef audit fill:#e2e8f0,stroke:#4a5568,color:#222
```

Colors: orange = raw sources, purple = seeds, blue = staging, green = intermediate, yellow = core marts,
red = finance and product marts, grey = audit.

## Models

| Layer | Model | What it does |
|---|---|---|
| Staging | `stg_metering__usage_events` | Parses 3 timestamp formats to UTC, normalizes names, removes duplicate deliveries (keeps the first, counts the rest) |
| Staging | `stg_crm__accounts` | Cleans company names, maps segment spellings, parses 3 date formats, flags test accounts by flag *or* name |
| Staging | `stg_billing__contract_changes` | Reads discounts sent as "12%" or "0.12", removes changes the sync sent twice |
| Staging | `stg_billing__invoices` | Types invoices, marks voided ones |
| Intermediate | `int_account_id_map` | Points merged duplicate account ids at the surviving account |
| Intermediate | `int_usage_events__validated` | Gives every event a verdict: billable, or a rejection reason |
| Intermediate | `int_usage_events__priced` | Prices each event at the list price in force on its usage date |
| Intermediate | `int_contract_versions` | Contract changelog to validity windows (SCD type 2) |
| Intermediate | `int_account_months` | Account x month spine, including empty months, so churn is visible |
| Intermediate | `int_account_monthly_billing` | Applies discount, commit minimum, true-up and overage; computed with all usage and with only the usage known at invoice time |
| Core | `fct_usage_daily` | Incremental daily usage per account and SKU, safe for late data |
| Core | `dim_accounts` | One row per real customer with status and current ARR |
| Finance | `fct_account_monthly_revenue` | Billable revenue, committed and usage ARR per account per month |
| Finance | `fct_arr_movements`, `fct_arr_bridge_monthly` | Why ARR changed, per account and per month |
| Finance | `fct_net_revenue_retention` | Trailing-12-month NRR and GRR, overall and by segment |
| Finance | `fct_billing_reconciliation` | Expected vs invoiced, split into late usage and billing errors |
| Product | `fct_gpu_unit_economics` | GPU-hours, revenue, compute cost and gross margin by GPU type |
| Audit | `audit_usage_quarantine`, `audit_pipeline_health_daily` | Rejected events with reasons, and a daily data-quality scorecard |

## How it is tested

| Kind | Examples |
|---|---|
| **Generic tests** | `unique`, `not_null`, `accepted_values`, `relationships` on every key |
| **Custom generic tests** (in `macros/`) | `reconciles_with` (totals match between layers), `accepted_range`, `expression_is_true` |
| **Singular tests** (in `tests/singular/`) | ARR bridge balances; incremental equals full rebuild; every event billed or quarantined; contract versions never overlap; no chained account merges |
| **Unit tests** (dbt 1.8+) | Three timestamp formats parse to the same UTC moment; "12%" equals "0.12"; price as-of the usage date; commit true-up vs overage vs pay-as-you-go; every ARR movement type; every rejection reason |
| **Model contracts** | Enforced column names and types on all core, finance and product marts |
| **Monitoring** | Source freshness on the metering feed; a warning when the daily rejection rate passes 3% |

Other dbt features used: incremental model (`delete+insert`), snapshot (YAML-defined, `check` strategy with
`hard_deletes`), seeds with explicit types, groups and `access: public` (dbt Mesh ownership), exposures,
project variables, an `on-run-start` hook, and analyses.

## Key design decisions

- **Staging never drops rows for being bad.** It types and de-duplicates. Validation happens once, in
  `int_usage_events__validated`, so every rejected row is still visible and countable.
- **Raw columns stay text.** The loader reads every CSV column as text, so all casting happens in tested SQL,
  not in a loader that fails silently.
- **Incremental on ingestion time, with a lookback.** Late events have old event dates but new ingestion times.
  Filtering on ingestion time and rebuilding whole groups makes the model correct and re-runnable.
- **Usage ARR is smoothed over 3 months.** Usage is spiky; a single quiet month should not read as churn.
- **Business rules live in data, not code.** Prices, GPU costs and SKU spellings are seeds with effective dates.
  Thresholds (invoice run time, tolerance, materiality) are project variables.

## Run it yourself

```bash
git clone https://github.com/prachiy5/ai-inference-revenue-dbt.git
cd ai-inference-revenue-dbt
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

python scripts/generate_data.py      # writes the raw CSV extracts to data/raw/
export DBT_PROFILES_DIR=.            # profiles.yml is in the repo (DuckDB, no credentials)
dbt build                            # seeds, snapshot, models, all tests

mf query --metrics arr,billable_revenue --group-by metric_time__month,account__segment
./scripts/prove_incremental.sh       # the late-arriving data check
dbt docs generate && dbt docs serve  # browse docs and lineage
```

Everything lands in `kestrel.duckdb`, which you can open with the DuckDB CLI or any SQL client.

## Project structure

```
├── scripts/
│   ├── generate_data.py          # simulated, messy raw extracts (deterministic)
│   ├── prove_incremental.sh      # incremental vs full-rebuild check used in CI
│   └── make_lineage.py           # builds the lineage diagram above from manifest.json
├── seeds/                        # price book, GPU costs, SKU spellings
├── models/
│   ├── staging/                  # crm, billing, metering
│   ├── intermediate/
│   ├── marts/{core,finance,product,audit,utilities}/
│   ├── semantic/                 # MetricFlow semantic models and metrics
│   └── exposures.yml
├── snapshots/                    # CRM account history
├── macros/                       # timestamp parsing, name cleaning, custom generic tests
├── tests/singular/ + fixtures/
├── analyses/                     # business questions
└── .github/workflows/ci.yml
```
