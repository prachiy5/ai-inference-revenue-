-- Q: Which committed customers are about to outgrow their contract (upsell), and which are paying
--    for capacity they don't use (renewal risk)? Last 3 closed months.
with recent as (
    select
        account_id,
        sum(committed_revenue_usd)                          as committed_usd,
        sum(usage_list_usd - discount_usd)                  as discounted_usage_usd
    from {{ ref('fct_account_monthly_revenue') }}
    where plan_type = 'committed_spend'
      and revenue_month between '2026-09-01' and '2026-11-01'
    group by 1
)
select
    a.account_name,
    a.segment,
    r.committed_usd,
    r.discounted_usage_usd,
    round(r.discounted_usage_usd / nullif(r.committed_usd, 0), 2)    as commit_utilization,
    case
        when r.discounted_usage_usd / nullif(r.committed_usd, 0) >= 1.2 then 'upsell: raise the commit'
        when r.discounted_usage_usd / nullif(r.committed_usd, 0) < 0.8 then 'renewal risk: under-using'
        else 'healthy'
    end                                                                as recommendation
from recent as r
join {{ ref('dim_accounts') }} as a using (account_id)
order by commit_utilization desc
