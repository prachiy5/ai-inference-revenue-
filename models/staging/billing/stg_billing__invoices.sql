with source as (
    select * from {{ source('billing', 'invoices') }}
)

select
    trim(invoice_id)                                        as invoice_id,
    upper(trim(account_id))                                 as account_id,
    try_strptime(trim(billing_period) || '-01', '%Y-%m-%d')::date
                                                            as billing_month,
    try_cast(invoice_date as date)                          as invoice_date,
    upper(trim(currency))                                   as currency,
    try_cast(amount_usd as decimal(18, 2))                  as amount_usd,
    lower(trim(status))                                     as invoice_status,
    lower(trim(status)) = 'void'                            as is_void
from source
