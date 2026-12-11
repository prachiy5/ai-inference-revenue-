{#-
  Revenue per account per month, and the run-rate (ARR) that finance reports.

  ARR for a consumption business has two parts:
    committed ARR = monthly commit x 12 (contractual, stable)
    usage ARR     = usage billed above the commit (or all usage for pay-as-you-go),
                    averaged over the trailing 3 months, x 12 (smooths spiky usage)
  Total ARR = committed ARR + usage ARR.
-#}
with billing as (
    select * from {{ ref('int_account_monthly_billing') }}
),

accounts as (
    select account_id, segment, region from {{ ref('stg_crm__accounts') }}
),

with_run_rate as (
    select
        billing.*,
        case when monthly_commit_usd > 0 then overage_usd else discounted_usage_usd end
                                                                as usage_revenue_usd,
        avg(case when monthly_commit_usd > 0 then overage_usd else discounted_usage_usd end) over (
            partition by billing.account_id
            order by revenue_month
            rows between 2 preceding and current row
        )                                                       as usage_mrr_t3m_usd
    from billing
)

select
    {{ surrogate_key(['with_run_rate.account_id', 'revenue_month']) }}::varchar
                                                                as account_month_id,
    with_run_rate.account_id::varchar                           as account_id,
    revenue_month::date                                         as revenue_month,
    coalesce(accounts.segment, 'unknown')::varchar              as segment,
    accounts.region::varchar                                    as region,
    plan_type::varchar                                          as plan_type,
    contract_id::varchar                                        as contract_id,
    round(usage_list_usd, 2)::decimal(18, 2)                    as usage_list_usd,
    round(serverless_list_usd, 2)::decimal(18, 2)               as serverless_list_usd,
    round(dedicated_list_usd, 2)::decimal(18, 2)                as dedicated_list_usd,
    round(discount_usd, 2)::decimal(18, 2)                      as discount_usd,
    round(monthly_commit_usd, 2)::decimal(18, 2)                as committed_revenue_usd,
    round(commit_true_up_usd, 2)::decimal(18, 2)                as commit_true_up_usd,
    round(overage_usd, 2)::decimal(18, 2)                       as overage_revenue_usd,
    round(usage_revenue_usd, 2)::decimal(18, 2)                 as usage_revenue_usd,
    round(billable_usd, 2)::decimal(18, 2)                      as billable_revenue_usd,
    round(monthly_commit_usd * 12, 2)::decimal(18, 2)           as committed_arr_usd,
    round(usage_mrr_t3m_usd * 12, 2)::decimal(18, 2)            as usage_arr_usd,
    round(monthly_commit_usd * 12 + usage_mrr_t3m_usd * 12, 2)::decimal(18, 2)
                                                                as arr_usd
from with_run_rate
left join accounts
    on with_run_rate.account_id = accounts.account_id
