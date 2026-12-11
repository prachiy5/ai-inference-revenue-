{#-
  Revenue assurance: does what we invoiced match what the metering data says we should bill?

  For every account-month:
    expected_billable_usd           what we should bill, using all usage we know about today
    expected_at_invoice_run_usd     what we could have billed with the usage that had arrived
                                    when the invoice ran (the 3rd of the next month)
    invoiced_usd                    what was actually invoiced (voided invoices excluded)

  The gap is split in two:
    late_usage_gap_usd   = expected - expected at invoice run   (data arrived after billing)
    billing_error_usd    = invoiced - expected at invoice run   (the billing system got it wrong)
-#}
with expected as (
    select
        account_id,
        revenue_month                                       as billing_month,
        plan_type,
        billable_usd                                        as expected_billable_usd,
        billable_at_invoice_run_usd                         as expected_at_invoice_run_usd
    from {{ ref('int_account_monthly_billing') }}
),

invoices as (
    select
        id_map.account_id,
        billing_month,
        count(*)                                            as invoice_count,
        sum(amount_usd)                                     as invoiced_usd,
        string_agg(invoice_id, ', ' order by invoice_id)    as invoice_ids
    from {{ ref('stg_billing__invoices') }} as invoices
    left join {{ ref('int_account_id_map') }} as id_map
        on invoices.account_id = id_map.source_account_id
    where not is_void
    group by 1, 2
),

billing_data as (
    -- the latest invoice run we have data for; later months have not been invoiced yet
    select max(invoice_date) as last_invoice_date
    from {{ ref('stg_billing__invoices') }}
),

joined as (
    select
        coalesce(expected.account_id, invoices.account_id)              as account_id,
        coalesce(expected.billing_month, invoices.billing_month)        as billing_month,
        expected.plan_type,
        coalesce(expected.expected_billable_usd, 0)                     as expected_billable_usd,
        coalesce(expected.expected_at_invoice_run_usd, 0)               as expected_at_invoice_run_usd,
        coalesce(invoices.invoiced_usd, 0)                              as invoiced_usd,
        coalesce(invoices.invoice_count, 0)                             as invoice_count,
        invoices.invoice_ids
    from expected
    full outer join invoices
        on expected.account_id = invoices.account_id
        and expected.billing_month = invoices.billing_month
),

measured as (
    select
        joined.*,
        {{ invoice_run_at('joined.billing_month') }} > billing_data.last_invoice_date + interval 1 day
                                                                        as is_open_month,
        invoiced_usd - expected_billable_usd                            as total_variance_usd,
        expected_billable_usd - expected_at_invoice_run_usd             as late_usage_gap_usd,
        invoiced_usd - expected_at_invoice_run_usd                      as billing_error_usd
    from joined
    cross join billing_data
)

select
    {{ surrogate_key(['account_id', 'billing_month']) }}::varchar
                                                                        as reconciliation_id,
    account_id::varchar                                                 as account_id,
    billing_month::date                                                 as billing_month,
    plan_type::varchar                                                  as plan_type,
    invoice_count::integer                                              as invoice_count,
    invoice_ids::varchar                                                as invoice_ids,
    round(expected_billable_usd, 2)::decimal(18, 2)                     as expected_billable_usd,
    round(expected_at_invoice_run_usd, 2)::decimal(18, 2)               as expected_at_invoice_run_usd,
    round(invoiced_usd, 2)::decimal(18, 2)                              as invoiced_usd,
    round(total_variance_usd, 2)::decimal(18, 2)                        as total_variance_usd,
    round(late_usage_gap_usd, 2)::decimal(18, 2)                        as late_usage_gap_usd,
    round(billing_error_usd, 2)::decimal(18, 2)                         as billing_error_usd,
    (case
        when is_open_month
            then 'not_yet_invoiced'
        when invoice_count = 0 and expected_billable_usd > {{ var('reconciliation_tolerance_usd') }}
            then 'missing_invoice'
        when invoice_count > 1
            then 'duplicate_invoice'
        when billing_error_usd > {{ var('reconciliation_tolerance_usd') }}
            then 'overbilled'
        when billing_error_usd < -{{ var('reconciliation_tolerance_usd') }}
            then 'underbilled'
        when late_usage_gap_usd > greatest(
                {{ var('reconciliation_tolerance_usd') }},
                {{ var('late_usage_materiality_pct') }} * expected_billable_usd
            )
            then 'late_usage_not_invoiced'
        else 'matched'
    end)::varchar                                                       as reconciliation_status
from measured
