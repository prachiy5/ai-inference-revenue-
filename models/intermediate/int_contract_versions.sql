{#-
  Turns the append-only contract changelog into versions with a validity window
  (a slowly changing dimension, type 2). Each change is valid until the next one.
  A cancellation starts a pay-as-you-go version with no commit and no discount.
-#}
with changes as (
    select
        changes.*,
        id_map.account_id                                   as canonical_account_id
    from {{ ref('stg_billing__contract_changes') }} as changes
    left join {{ ref('int_account_id_map') }} as id_map
        on changes.account_id = id_map.source_account_id
),

versions as (
    select
        change_id,
        contract_id,
        canonical_account_id                                as account_id,
        change_type,
        case when change_type = 'cancellation' then 'payg' else coalesce(plan_type, 'payg') end
                                                            as plan_type,
        case when change_type = 'cancellation' then 0 else coalesce(monthly_commit_usd, 0) end
                                                            as monthly_commit_usd,
        case when change_type = 'cancellation' then 0 else coalesce(discount_pct, 0) end
                                                            as discount_pct,
        effective_date                                      as valid_from,
        lead(effective_date) over (
            partition by canonical_account_id order by effective_date, recorded_at
        )                                                   as valid_to,
        recorded_at,
        recorded_at > effective_date                        as was_backdated
    from changes
)

select
    *,
    valid_to is null                                        as is_current
from versions
