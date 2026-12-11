-- Every usage event that was NOT billed, and why. Nothing is dropped silently.
select
    event_id::varchar                   as event_id,
    rejection_reason::varchar           as rejection_reason,
    source_account_id::varchar          as source_account_id,
    product_line::varchar               as product_line,
    model_name::varchar                 as model_name,
    gpu_type::varchar                   as gpu_type,
    input_tokens,
    output_tokens,
    gpu_seconds,
    event_at::timestamp                 as event_at,
    ingested_at::timestamp              as ingested_at
from {{ ref('int_usage_events__validated') }}
where not is_billable
