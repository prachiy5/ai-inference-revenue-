{#-
  Dedicated GPU unit economics by month and GPU type: hours sold, revenue at list price,
  what those GPU-hours cost us, and the gross margin. Costs also change over time,
  so they are joined as-of the usage date, just like prices.
-#}
with usage as (
    select * from {{ ref('fct_usage_daily') }}
    where product_line = 'dedicated'
),

costs as (
    select * from {{ ref('gpu_unit_costs') }}
),

costed as (
    select
        usage.usage_month,
        usage.sku                                               as gpu_type,
        usage.account_id,
        usage.gpu_hours,
        usage.list_amount_usd,
        usage.gpu_hours * costs.cost_per_gpu_hour_usd           as compute_cost_usd
    from usage
    left join costs
        on costs.gpu_type = usage.sku
        and usage.usage_date >= costs.effective_from
        and usage.usage_date < coalesce(costs.effective_to, '9999-12-31'::date)
)

select
    {{ surrogate_key(['usage_month', 'gpu_type']) }}::varchar     as gpu_month_id,
    usage_month::date                                                               as usage_month,
    gpu_type::varchar                                                               as gpu_type,
    count(distinct account_id)::integer                                             as active_accounts,
    round(sum(gpu_hours), 2)::double                                                as gpu_hours,
    round(sum(list_amount_usd), 2)::decimal(18, 2)                                  as list_revenue_usd,
    round(sum(compute_cost_usd), 2)::decimal(18, 2)                                 as compute_cost_usd,
    round(sum(list_amount_usd) - sum(compute_cost_usd), 2)::decimal(18, 2)          as gross_margin_usd,
    round((sum(list_amount_usd) - sum(compute_cost_usd)) / nullif(sum(list_amount_usd), 0), 4)::decimal(9, 4)
                                                                                    as gross_margin_pct,
    round(sum(list_amount_usd) / nullif(sum(gpu_hours), 0), 4)::decimal(18, 4)      as revenue_per_gpu_hour_usd
from costed
group by usage_month, gpu_type
