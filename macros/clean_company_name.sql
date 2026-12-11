{#-
  "  BLUEFIN FINANCE , Inc. " -> "Bluefin Finance"
  Trims, collapses spaces, drops legal suffixes and fixes ALL-CAPS names.
  Short words (AI, ML) stay upper case.
-#}
{% macro clean_company_name(column) -%}
    array_to_string(
        list_transform(
            string_split(
                regexp_replace(
                    regexp_replace(trim({{ column }}), '\s+', ' ', 'g'),
                    '[,]?\s+(inc\.?|llc|ltd\.?|corp\.?)$', '', 'i'
                ),
                ' '
            ),
            lambda w: case when length(w) <= 2 then upper(w) else upper(w[1]) || lower(w[2:]) end
        ),
        ' '
    )
{%- endmacro %}
