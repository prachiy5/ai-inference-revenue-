{#-
  Prices each billable event at the list price that was in effect on the day it happened.
  Prices change (the Llama 70B and H100 price cuts), so this is an "as-of" join on the
  price book's effective_from / effective_to window, not a join on sku alone.
-#}
with events as (
    select * from {{ ref('int_usage_events__validated') }}
    where is_billable
),

prices as (
    select * from {{ ref('price_book') }}
),

priced as (
    select
        events.event_id,
        events.account_id,
        events.product_line,
        events.sku,
        events.event_at,
        events.usage_date,
        date_trunc('month', events.usage_date)::date                as usage_month,
        events.ingested_at,
        coalesce(events.input_tokens, 0)                            as input_tokens,
        coalesce(events.output_tokens, 0)                           as output_tokens,
        coalesce(events.gpu_seconds, 0) / 3600.0                    as gpu_hours,
        p_in.unit_price_usd                                         as input_price_per_1m,
        p_out.unit_price_usd                                        as output_price_per_1m,
        p_gpu.unit_price_usd                                        as gpu_hour_price,
        case events.product_line
            when 'serverless' then
                coalesce(events.input_tokens, 0) / 1e6 * p_in.unit_price_usd
                + coalesce(events.output_tokens, 0) / 1e6 * p_out.unit_price_usd
            when 'dedicated' then
                coalesce(events.gpu_seconds, 0) / 3600.0 * p_gpu.unit_price_usd
        end                                                         as list_amount_usd
    from events
    left join prices as p_in
        on events.product_line = 'serverless'
        and p_in.sku = events.sku
        and p_in.usage_unit = 'input_tokens_1m'
        and events.usage_date >= p_in.effective_from
        and events.usage_date < coalesce(p_in.effective_to, '9999-12-31'::date)
    left join prices as p_out
        on events.product_line = 'serverless'
        and p_out.sku = events.sku
        and p_out.usage_unit = 'output_tokens_1m'
        and events.usage_date >= p_out.effective_from
        and events.usage_date < coalesce(p_out.effective_to, '9999-12-31'::date)
    left join prices as p_gpu
        on events.product_line = 'dedicated'
        and p_gpu.sku = events.sku
        and p_gpu.usage_unit = 'gpu_hour'
        and events.usage_date >= p_gpu.effective_from
        and events.usage_date < coalesce(p_gpu.effective_to, '9999-12-31'::date)
)

select * from priced
