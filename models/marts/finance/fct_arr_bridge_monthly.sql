-- The monthly ARR bridge: opening ARR + new + expansion + reactivation - contraction - churn = closing ARR.
with movements as (
    select * from {{ ref('fct_arr_movements') }}
),

months as (
    select distinct revenue_month from {{ ref('fct_account_monthly_revenue') }}
)

select
    months.revenue_month::date                                                          as revenue_month,
    coalesce(sum(opening_arr_usd), 0)::decimal(18, 2)                                   as opening_arr_usd,
    coalesce(sum(arr_change_usd) filter (where movement_type = 'new'), 0)::decimal(18, 2)          as new_arr_usd,
    coalesce(sum(arr_change_usd) filter (where movement_type = 'expansion'), 0)::decimal(18, 2)    as expansion_arr_usd,
    coalesce(sum(arr_change_usd) filter (where movement_type = 'reactivation'), 0)::decimal(18, 2) as reactivation_arr_usd,
    coalesce(sum(arr_change_usd) filter (where movement_type = 'contraction'), 0)::decimal(18, 2)  as contraction_arr_usd,
    coalesce(sum(arr_change_usd) filter (where movement_type = 'churn'), 0)::decimal(18, 2)        as churned_arr_usd,
    coalesce(sum(closing_arr_usd), 0)::decimal(18, 2)                                   as closing_arr_usd,
    count(*) filter (where movement_type = 'new')::integer                              as new_accounts,
    count(*) filter (where movement_type = 'churn')::integer                            as churned_accounts
from months
left join movements using (revenue_month)
group by 1
