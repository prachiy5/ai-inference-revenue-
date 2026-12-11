-- Daily data-quality scorecard for the metering feed: volume, duplicates, late arrivals, rejections.
with events as (
    select * from {{ ref('int_usage_events__validated') }}
)

select
    usage_date::date                                                            as usage_date,
    count(*)::bigint                                                            as events,
    count(*) filter (where delivery_count > 1)::bigint                          as events_delivered_twice,
    count(*) filter (where ingested_at > event_at + interval 1 day)::bigint     as late_events,
    count(*) filter (where rejection_reason = 'test_account')::bigint          as test_account_events,
    count(*) filter (where not is_billable and rejection_reason != 'test_account')::bigint
                                                                                as rejected_events,
    round(count(*) filter (where ingested_at > event_at + interval 1 day) / count(*), 4)::double
                                                                                as late_event_rate,
    round(
        count(*) filter (where not is_billable and rejection_reason != 'test_account')
        / nullif(count(*) filter (where rejection_reason is distinct from 'test_account'), 0),
        4
    )::double                                                                   as rejection_rate
from events
where usage_date is not null
group by 1
