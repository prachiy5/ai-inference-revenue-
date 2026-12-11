{#-
  Metering services send timestamps three different ways:
    2026-03-04T13:22:11Z          ISO 8601 in UTC
    2026-03-04 05:22:11-08:00     local time with a UTC offset
    1772630531000                 epoch milliseconds
  This returns one naive TIMESTAMP in UTC, or NULL if the value can't be read.
-#}
{% macro parse_event_timestamp(column) -%}
    case
        when {{ column }} is null or trim({{ column }}) = '' then null
        when regexp_full_match(trim({{ column }}), '\d{13}') then epoch_ms(trim({{ column }})::bigint)
        else (try_cast(trim({{ column }}) as timestamptz) at time zone 'UTC')
    end
{%- endmacro %}
