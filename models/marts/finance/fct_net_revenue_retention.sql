{#-
  Trailing-12-month net and gross revenue retention, overall and by segment.
  The cohort is every account that had ARR 12 months earlier.
    NRR = their ARR now / their ARR then              (expansion counts, can exceed 100%)
    GRR = their ARR now, capped at the old value / then (only losses count, max 100%)
-#}
with arr as (
    select account_id, segment, revenue_month, arr_usd
    from {{ ref('fct_account_monthly_revenue') }}
),

paired_with_month as (
    select
        (base_month + interval 12 month)::date          as revenue_month,
        segment,
        account_id,
        starting_arr_usd,
        ending_arr_usd
    from (
        select
            base.revenue_month                          as base_month,
            base.segment,
            base.account_id,
            base.arr_usd                                as starting_arr_usd,
            coalesce(now_.arr_usd, 0)                   as ending_arr_usd
        from arr as base
        left join arr as now_
            on now_.account_id = base.account_id
            and now_.revenue_month = base.revenue_month + interval 12 month
        where base.arr_usd > 0
          and base.revenue_month + interval 12 month <= '{{ var("as_of_date") }}'::date
    )
),

rolled_up as (
    select
        revenue_month,
        coalesce(segment, 'all')                        as segment,
        count(*)                                        as cohort_accounts,
        count(*) filter (where ending_arr_usd = 0)      as churned_accounts,
        sum(starting_arr_usd)                           as starting_arr_usd,
        sum(ending_arr_usd)                             as ending_arr_usd,
        sum(least(ending_arr_usd, starting_arr_usd))    as retained_arr_usd
    from paired_with_month
    group by grouping sets ((revenue_month, segment), (revenue_month))
)

select
    {{ surrogate_key(['revenue_month', 'segment']) }}::varchar  as retention_id,
    revenue_month::date                                         as revenue_month,
    segment::varchar                                            as segment,
    cohort_accounts::integer                                    as cohort_accounts,
    churned_accounts::integer                                   as churned_accounts,
    round(starting_arr_usd, 2)::decimal(18, 2)                  as starting_arr_usd,
    round(ending_arr_usd, 2)::decimal(18, 2)                    as ending_arr_usd,
    round(ending_arr_usd / nullif(starting_arr_usd, 0), 4)::decimal(9, 4)
                                                                as net_revenue_retention,
    round(retained_arr_usd / nullif(starting_arr_usd, 0), 4)::decimal(9, 4)
                                                                as gross_revenue_retention
from rolled_up
