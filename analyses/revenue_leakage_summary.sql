-- Q: How much money did billing get wrong, and why?
-- Positive = customers were overcharged (credits owed). Negative = we under-charged (revenue lost).
select
    reconciliation_status,
    count(*)                                    as account_months,
    sum(billing_error_usd)                      as billing_error_usd,
    sum(late_usage_gap_usd)                     as late_usage_not_invoiced_usd
from {{ ref('fct_billing_reconciliation') }}
where reconciliation_status != 'not_yet_invoiced'
group by 1
order by abs(sum(billing_error_usd)) + sum(late_usage_gap_usd) desc
