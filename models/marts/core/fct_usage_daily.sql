{{
    config(
        materialized = 'incremental',
        incremental_strategy = 'delete+insert',
        unique_key = 'usage_day_id',
        on_schema_change = 'fail'
    )
}}

{#-
  Daily usage per account and SKU. Incremental, and safe for late-arriving data.

  The trap: filtering new rows on the usage date misses an event that happens on the 1st
  but arrives on the 9th. So this model:
    1. finds rows that were INGESTED since the last run (minus a small lookback for clock skew),
    2. collects the (account, day, sku) groups those rows touch,
    3. rebuilds those whole groups from all events and replaces them (delete+insert).
  Re-running it gives the same answer, and a test checks it matches a full rebuild.
-#}

with events as (
    select * from {{ ref('int_usage_events__priced') }}
),

{% if is_incremental() %}
touched_groups as (
    select distinct account_id, usage_date, sku
    from events
    where ingested_at > (
        select max(last_ingested_at) - interval {{ var('ingestion_lookback_days') }} day
        from {{ this }}
    )
),

events_to_rebuild as (
    select events.*
    from events
    inner join touched_groups using (account_id, usage_date, sku)
),
{% else %}
events_to_rebuild as (
    select * from events
),
{% endif %}

daily as (
    select
        {{ surrogate_key(['account_id', 'usage_date', 'sku']) }}   as usage_day_id,
        account_id,
        usage_date,
        date_trunc('month', usage_date)::date                                       as usage_month,
        product_line,
        sku,
        count(*)                                                                    as event_count,
        sum(input_tokens)                                                           as input_tokens,
        sum(output_tokens)                                                          as output_tokens,
        sum(gpu_hours)                                                              as gpu_hours,
        sum(list_amount_usd)                                                        as list_amount_usd,
        max(ingested_at)                                                            as last_ingested_at
    from events_to_rebuild
    group by all
)

select
    usage_day_id::varchar                       as usage_day_id,
    account_id::varchar                         as account_id,
    usage_date::date                            as usage_date,
    usage_month::date                           as usage_month,
    product_line::varchar                       as product_line,
    sku::varchar                                as sku,
    event_count::bigint                         as event_count,
    input_tokens::bigint                        as input_tokens,
    output_tokens::bigint                       as output_tokens,
    round(gpu_hours, 4)::double                 as gpu_hours,
    round(list_amount_usd, 6)::double           as list_amount_usd,
    last_ingested_at::timestamp                 as last_ingested_at
from daily
