-- Conservation check: every de-duplicated event is either billed or quarantined. None vanish.
with counts as (
    select
        (select count(*) from {{ ref('stg_metering__usage_events') }})      as staged,
        (select count(*) from {{ ref('int_usage_events__priced') }})        as billed,
        (select count(*) from {{ ref('audit_usage_quarantine') }})          as quarantined
)
select * from counts where staged != billed + quarantined
