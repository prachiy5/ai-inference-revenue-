{#-
  One row per account per month, from the account's first activity to the reporting date,
  including months with no usage. Without the empty months you cannot see churn.
-#}
with months as (
    {{ date_spine('month', "'2025-01-01'", "date_trunc('month', '" ~ var('as_of_date') ~ "'::date)") }}
),

first_activity as (
    select account_id, min(usage_month) as first_month
    from {{ ref('int_usage_events__priced') }}
    group by 1
    union all
    select account_id, date_trunc('month', min(valid_from))::date
    from {{ ref('int_contract_versions') }}
    group by 1
),

account_start as (
    select account_id, min(first_month) as first_month
    from first_activity
    group by 1
)

select
    account_start.account_id,
    months.date_month::date                                 as revenue_month
from account_start
inner join months
    on months.date_month >= account_start.first_month
