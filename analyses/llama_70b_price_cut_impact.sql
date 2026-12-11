-- Q: On 2026-06-01 Llama 3.1 70B dropped from $0.88 to $0.60 per million tokens (-32%).
--    Did volume grow enough to make up for the lower price?
select
    case when usage_date < '2026-06-01' then 'before (Mar-May)' else 'after (Jun-Aug)' end as period,
    sum(input_tokens + output_tokens) / 1e9                 as billion_tokens,
    sum(list_amount_usd)                                    as list_revenue_usd,
    count(distinct account_id)                              as accounts
from {{ ref('fct_usage_daily') }}
where sku = 'llama-3.1-70b-instruct'
  and usage_date between '2026-03-01' and '2026-08-31'
group by 1
order by 1 desc
