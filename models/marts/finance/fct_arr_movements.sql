{#-
  Why ARR changed, per account per month (the "ARR waterfall" finance uses).
    new          : first month with ARR
    reactivation : ARR again after it had dropped to zero
    expansion    : ARR went up
    contraction  : ARR went down but not to zero
    churn        : ARR went to zero
-#}
with revenue as (
    select account_id, revenue_month, segment, arr_usd
    from {{ ref('fct_account_monthly_revenue') }}
),

with_prior as (
    select
        *,
        coalesce(lag(arr_usd) over (partition by account_id order by revenue_month), 0)
                                                                    as prior_arr_usd,
        coalesce(
            max(arr_usd) over (
                partition by account_id order by revenue_month
                rows between unbounded preceding and 1 preceding
            ),
            0
        ) > 0                                                       as was_ever_active
    from revenue
)

select
    {{ surrogate_key(['account_id', 'revenue_month']) }}::varchar
                                                                    as account_month_id,
    account_id::varchar                                             as account_id,
    revenue_month::date                                             as revenue_month,
    segment::varchar                                                as segment,
    prior_arr_usd::decimal(18, 2)                                   as opening_arr_usd,
    arr_usd::decimal(18, 2)                                         as closing_arr_usd,
    (arr_usd - prior_arr_usd)::decimal(18, 2)                       as arr_change_usd,
    (case
        when prior_arr_usd = 0 and arr_usd > 0 and not was_ever_active then 'new'
        when prior_arr_usd = 0 and arr_usd > 0 then 'reactivation'
        when prior_arr_usd > 0 and arr_usd = 0 then 'churn'
        when arr_usd > prior_arr_usd then 'expansion'
        when arr_usd < prior_arr_usd then 'contraction'
        else 'flat'
    end)::varchar                                                   as movement_type
from with_prior
where not (prior_arr_usd = 0 and arr_usd = 0)
