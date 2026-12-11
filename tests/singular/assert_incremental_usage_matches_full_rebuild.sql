-- The incremental fct_usage_daily must hold exactly what a full rebuild would produce,
-- group by group. This catches late-arriving events the incremental logic failed to pick up.
with full_rebuild as (
    select
        account_id,
        usage_date,
        sku,
        count(*)                as event_count,
        sum(list_amount_usd)    as list_amount_usd
    from {{ ref('int_usage_events__priced') }}
    group by all
),

incremental as (
    select account_id, usage_date, sku, event_count, list_amount_usd
    from {{ ref('fct_usage_daily') }}
)

select
    coalesce(f.account_id, i.account_id)    as account_id,
    coalesce(f.usage_date, i.usage_date)    as usage_date,
    coalesce(f.sku, i.sku)                  as sku,
    f.event_count                           as expected_events,
    i.event_count                           as actual_events
from full_rebuild as f
full outer join incremental as i
    using (account_id, usage_date, sku)
where f.event_count is distinct from i.event_count
   or abs(coalesce(f.list_amount_usd, 0) - coalesce(i.list_amount_usd, 0)) > 0.001
