{#- Stable hashed key from one or more columns (nulls are handled so they never collide with real values). -#}
{% macro surrogate_key(columns) -%}
    md5(concat_ws('|'
    {%- for col in columns %}
        , coalesce(cast({{ col }} as varchar), '_null_')
    {%- endfor %}
    ))
{%- endmacro %}
