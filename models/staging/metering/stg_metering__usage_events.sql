{#-
  Light cleaning only: types, timestamps in UTC, normalized names, and de-duplication.
  Rows are never dropped for being "bad" here. Validation happens in
  int_usage_events__validated, so rejected rows stay visible in the audit model.
-#}
with source as (
    select * from {{ source('metering', 'usage_events') }}
),

typed as (
    select
        trim(event_id)                                          as event_id,
        nullif(upper(trim(account_id)), '')                     as account_id,
        lower(trim(product_line))                               as product_line,
        nullif(lower(trim(model_name)), '')                     as model_name,
        nullif(lower(trim(gpu_type)), '')                       as gpu_type,
        try_cast(nullif(input_tokens, '') as bigint)            as input_tokens,
        try_cast(nullif(output_tokens, '') as bigint)           as output_tokens,
        try_cast(nullif(gpu_seconds, '') as bigint)             as gpu_seconds,
        {{ parse_event_timestamp('event_ts') }}                 as event_at,
        event_ts                                                as event_ts_raw,
        try_cast(ingested_at as timestamptz) at time zone 'UTC' as ingested_at,
        lower(trim(region))                                     as region
    from source
),

deduplicated as (
    -- Delivery is at-least-once. Keep the first delivery of each event_id
    -- and remember how many times it arrived.
    select
        *,
        count(*) over (partition by event_id)                   as delivery_count
    from typed
    qualify row_number() over (partition by event_id order by ingested_at) = 1
)

select
    *,
    event_at::date                                              as usage_date
from deduplicated
