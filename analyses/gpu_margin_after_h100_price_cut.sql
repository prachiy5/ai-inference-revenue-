-- Q: The H100 list price was cut from $3.95 to $3.25 on 2026-04-01. What did it do to GPU gross margin?
select usage_month, gpu_type, gpu_hours, list_revenue_usd, compute_cost_usd, gross_margin_pct
from {{ ref('fct_gpu_unit_economics') }}
where gpu_type = 'h100-80gb'
  and usage_month between '2026-01-01' and '2026-06-01'
order by usage_month
