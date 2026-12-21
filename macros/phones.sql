{#
    EHR phone numbers arrive in many formats: 5551234567, (555) 123-4567, 555-123-4567, 555 123 4567,
    555.123.4567, +15551234567, +1 (555) 123-4567, 1-555-123-4567, 15551234567 and 5551234567 ext. 2.

    normalize_phone returns +1 followed by the 10-digit number, the format the CRM uses, or null when
    the number doesn't reduce to a 10-digit US number. phone_extension returns the extension digits.
#}

{% macro phone_digits(column) -%}
    regexp_replace(regexp_replace({{ column }}, '(?i)\s*ext\.?\s*[0-9]+\s*$', ''), '[^0-9]', '', 'g')
{%- endmacro %}

{% macro normalize_phone(column) -%}
    {%- set digits = phone_digits(column) -%}
    case
        when length({{ digits }}) = 10 then '+1' || {{ digits }}
        when length({{ digits }}) = 11 and starts_with({{ digits }}, '1') then '+' || {{ digits }}
    end
{%- endmacro %}

{% macro phone_extension(column) -%}
    nullif(regexp_extract({{ column }}, '(?i)ext\.?\s*([0-9]+)\s*$', 1), '')
{%- endmacro %}
