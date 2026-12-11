with source as (
    select * from {{ source('crm', 'crm_accounts') }}
),

cleaned as (
    select
        upper(trim(account_id))                                         as account_id,
        nullif(upper(trim(merged_into_account_id)), '')                 as merged_into_account_id,
        {{ clean_company_name('account_name') }}                       as account_name,
        trim(account_name)                                              as account_name_raw,
        case regexp_replace(lower(coalesce(segment, '')), '[^a-z]', '', 'g')
            when 'startup' then 'startup'
            when 'midmarket' then 'mid_market'
            when 'mm' then 'mid_market'
            when 'enterprise' then 'enterprise'
            when 'ent' then 'enterprise'
            else 'unknown'
        end                                                             as segment,
        upper(trim(region))                                             as region,
        nullif(trim(sales_owner), '')                                   as sales_owner,
        try_strptime(trim(created_at), ['%Y-%m-%d %H:%M:%S', '%Y-%m-%d', '%m/%d/%Y'])::date
                                                                        as created_date,
        -- The test flag is unreliable, so internal and test accounts are also caught by name.
        (
            lower(trim(coalesce(is_test_account, ''))) in ('true', 'yes', 'y', '1')
            or account_name ilike '%test%'
            or account_name ilike '%internal%'
        )                                                               as is_test_account,
        try_strptime(updated_at, '%Y-%m-%d %H:%M:%S')                   as updated_at
    from source
)

select * from cleaned
