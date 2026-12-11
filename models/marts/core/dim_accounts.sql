with accounts as (
    select * from {{ ref('stg_crm__accounts') }}
    where merged_into_account_id is null
),

merged_ids as (
    select
        merged_into_account_id                                  as account_id,
        string_agg(account_id, ', ' order by account_id)        as merged_account_ids
    from {{ ref('stg_crm__accounts') }}
    where merged_into_account_id is not null
    group by 1
),

usage as (
    select account_id, min(usage_date) as first_usage_date, max(usage_date) as last_usage_date
    from {{ ref('fct_usage_daily') }}
    group by 1
),

revenue as (
    select
        account_id,
        min(revenue_month) filter (where billable_revenue_usd > 0)     as first_revenue_month,
        sum(billable_revenue_usd)                                       as lifetime_billable_revenue_usd,
        max_by(arr_usd, revenue_month)                                  as current_arr_usd,
        max_by(plan_type, revenue_month)                                as current_plan_type
    from {{ ref('fct_account_monthly_revenue') }}
    group by 1
)

select
    accounts.account_id::varchar                                        as account_id,
    accounts.account_name::varchar                                      as account_name,
    accounts.segment::varchar                                           as segment,
    accounts.region::varchar                                            as region,
    accounts.sales_owner::varchar                                       as sales_owner,
    accounts.created_date::date                                         as created_date,
    accounts.is_test_account::boolean                                   as is_test_account,
    merged_ids.merged_account_ids::varchar                              as merged_account_ids,
    usage.first_usage_date::date                                        as first_usage_date,
    usage.last_usage_date::date                                         as last_usage_date,
    revenue.first_revenue_month::date                                   as first_revenue_month,
    coalesce(revenue.current_plan_type, 'payg')::varchar                as current_plan_type,
    round(coalesce(revenue.current_arr_usd, 0), 2)::decimal(18, 2)      as current_arr_usd,
    round(coalesce(revenue.lifetime_billable_revenue_usd, 0), 2)::decimal(18, 2)
                                                                        as lifetime_billable_revenue_usd,
    (case
        when accounts.is_test_account then 'internal'
        when revenue.first_revenue_month is null then 'never_active'
        when coalesce(revenue.current_arr_usd, 0) > 0 then 'active'
        else 'churned'
    end)::varchar                                                       as account_status
from accounts
left join merged_ids using (account_id)
left join usage using (account_id)
left join revenue using (account_id)
