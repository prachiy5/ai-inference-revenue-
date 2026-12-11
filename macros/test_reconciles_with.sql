{#-
  Custom generic test: the total of a column must match the total of a column in another model,
  within a tolerance. Use it to prove nothing was lost or double counted between layers.

    columns:
      - name: list_amount_usd
        data_tests:
          - reconciles_with:
              to: ref('int_usage_events__priced')
              to_column: list_amount_usd
              tolerance: 0.01
-#}
{% test reconciles_with(model, column_name, to, to_column, tolerance=0.01) %}
with a as (select coalesce(sum({{ column_name }}), 0) as total from {{ model }}),
     b as (select coalesce(sum({{ to_column }}), 0) as total from {{ to }})
select a.total as model_total, b.total as compare_total, a.total - b.total as difference
from a cross join b
where abs(a.total - b.total) > {{ tolerance }}
{% endtest %}
