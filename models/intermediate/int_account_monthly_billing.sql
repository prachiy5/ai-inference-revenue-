{#-
  What each account owes each month, using the pricing rules:

    discounted usage = usage at list price x (1 - contract discount)
    pay-as-you-go    : billable = discounted usage
    committed spend  : billable = greater of (monthly commit, discounted usage)
                       commit shortfall ("true-up") = commit - usage, when usage is below it
                       overage                      = usage - commit, when usage is above it

  It is computed twice: with all usage we know about now, and with only the usage that had
  arrived when the billing system ran the invoice. The difference is revenue lost to late data.
-#}
with account_months as (
    select * from {{ ref('int_account_months') }}
),

usage as (
    select
        account_id,
        usage_month,
        sum(list_amount_usd)                                                as usage_list_usd,
        sum(list_amount_usd) filter (where product_line = 'serverless')     as serverless_list_usd,
        sum(list_amount_usd) filter (where product_line = 'dedicated')      as dedicated_list_usd,
        sum(list_amount_usd) filter (
            where ingested_at <= {{ invoice_run_at('usage_month') }}
        )                                                                   as usage_list_at_invoice_run_usd
    from {{ ref('int_usage_events__priced') }}
    group by 1, 2
),

contracts as (
    select * from {{ ref('int_contract_versions') }}
),

joined as (
    select
        account_months.account_id,
        account_months.revenue_month,
        coalesce(contracts.plan_type, 'payg')                               as plan_type,
        contracts.contract_id,
        coalesce(contracts.monthly_commit_usd, 0)::double                   as monthly_commit_usd,
        coalesce(contracts.discount_pct, 0)::double                         as discount_pct,
        coalesce(usage.usage_list_usd, 0)                                   as usage_list_usd,
        coalesce(usage.serverless_list_usd, 0)                              as serverless_list_usd,
        coalesce(usage.dedicated_list_usd, 0)                               as dedicated_list_usd,
        coalesce(usage.usage_list_at_invoice_run_usd, 0)                    as usage_list_at_invoice_run_usd
    from account_months
    left join usage
        on account_months.account_id = usage.account_id
        and account_months.revenue_month = usage.usage_month
    left join contracts
        on account_months.account_id = contracts.account_id
        and account_months.revenue_month >= contracts.valid_from
        and account_months.revenue_month < coalesce(contracts.valid_to, '9999-12-31'::date)
),

billed as (
    select
        *,
        usage_list_usd * (1 - discount_pct)                                 as discounted_usage_usd,
        usage_list_usd * discount_pct                                       as discount_usd,
        greatest(monthly_commit_usd - usage_list_usd * (1 - discount_pct), 0)
                                                                            as commit_true_up_usd,
        case when monthly_commit_usd > 0
            then greatest(usage_list_usd * (1 - discount_pct) - monthly_commit_usd, 0)
            else 0
        end                                                                 as overage_usd,
        greatest(monthly_commit_usd, usage_list_usd * (1 - discount_pct))  as billable_usd,
        greatest(monthly_commit_usd, usage_list_at_invoice_run_usd * (1 - discount_pct))
                                                                            as billable_at_invoice_run_usd
    from joined
)

select * from billed
