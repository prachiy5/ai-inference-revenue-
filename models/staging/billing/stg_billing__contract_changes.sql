with source as (
    select * from {{ source('billing', 'contract_changes') }}
),

typed as (
    select
        trim(change_id)                                     as change_id,
        trim(contract_id)                                   as contract_id,
        upper(trim(account_id))                             as account_id,
        lower(trim(change_type))                            as change_type,
        nullif(lower(trim(plan_type)), '')                  as plan_type,
        try_cast(nullif(monthly_commit_usd, '') as decimal(18, 2))
                                                            as monthly_commit_usd,
        -- discounts arrive as "12%" or "0.12"
        case
            when nullif(trim(discount_pct), '') is null then null
            when trim(discount_pct) like '%\%%' escape '\'
                then try_cast(replace(trim(discount_pct), '%', '') as decimal(9, 4)) / 100
            else try_cast(trim(discount_pct) as decimal(9, 4))
        end                                                 as discount_pct,
        try_cast(nullif(term_months, '') as integer)        as term_months,
        try_cast(effective_date as date)                    as effective_date,
        try_cast(recorded_at as timestamp)                  as recorded_at
    from source
),

deduplicated as (
    -- the CRM-to-billing sync can deliver the same change twice
    select *
    from typed
    qualify row_number() over (partition by change_id order by recorded_at) = 1
)

select * from deduplicated
