{#-
  The "loader" step. For every source table, create a view over its CSV extract:
      crm.crm_accounts  ->  select * from read_csv('data/raw/crm_accounts.csv', all_varchar = true)
  All columns stay text, exactly as the upstream systems sent them.
  Runs on every invocation (on-run-start), costs nothing, and lets unit tests see the raw columns.
-#}
{% macro register_raw_files() %}
    {% if execute %}
        {% for source in graph.sources.values() %}
            {% set folder = source.source_meta.get('raw_folder') or source.meta.get('raw_folder') %}
            {% if folder %}
                {% do run_query("create schema if not exists " ~ source.schema) %}
                {% do run_query(
                    "create or replace view " ~ source.schema ~ "." ~ source.identifier ~
                    " as select * from read_csv('" ~ folder ~ "/" ~ source.identifier ~ ".csv', header = true, all_varchar = true)"
                ) %}
            {% endif %}
        {% endfor %}
    {% endif %}
{% endmacro %}
