{#- When the billing system invoiced a given month (month start date in, timestamp out). -#}
{% macro invoice_run_at(month_column) -%}
    ({{ month_column }} + interval 1 month)::timestamp + interval {{ var('invoice_run_offset_hours') }} hour
{%- endmacro %}
