{#-
  Every de-duplicated event with one verdict: billable, or rejected with a reason.
  Nothing is silently dropped. Rejected rows feed audit_usage_quarantine.
-#}
with events as (
    select * from {{ ref('stg_metering__usage_events') }}
),

id_map as (
    select * from {{ ref('int_account_id_map') }}
),

accounts as (
    select account_id, is_test_account from {{ ref('stg_crm__accounts') }}
),

skus as (
    select raw_name, product_line, sku from {{ ref('sku_aliases') }}
),

joined as (
    select
        events.*,
        id_map.account_id                                   as canonical_account_id,
        accounts.is_test_account,
        skus.sku
    from events
    left join id_map
        on events.account_id = id_map.source_account_id
    left join accounts
        on id_map.account_id = accounts.account_id
    left join skus
        on skus.product_line = events.product_line
        and skus.raw_name = case
            when events.product_line = 'dedicated' then events.gpu_type
            else events.model_name
        end
)

select
    event_id,
    canonical_account_id                                    as account_id,
    account_id                                              as source_account_id,
    product_line,
    sku,
    model_name,
    gpu_type,
    input_tokens,
    output_tokens,
    gpu_seconds,
    event_at,
    usage_date,
    ingested_at,
    region,
    delivery_count,
    case
        when account_id is null then 'missing_account_id'
        when canonical_account_id is null then 'unknown_account'
        when is_test_account then 'test_account'
        when event_at is null then 'unreadable_timestamp'
        when usage_date > '{{ var("as_of_date") }}'::date then 'after_reporting_date'
        when sku is null then 'unknown_sku'
        when least(coalesce(input_tokens, 0), coalesce(output_tokens, 0), coalesce(gpu_seconds, 0)) < 0
            then 'negative_quantity'
        when product_line = 'serverless' and coalesce(input_tokens, 0) + coalesce(output_tokens, 0) = 0
            then 'zero_quantity'
        when product_line = 'dedicated' and coalesce(gpu_seconds, 0) = 0 then 'zero_quantity'
    end                                                     as rejection_reason,
    rejection_reason is null                                as is_billable
from joined
