{#
    Timestamp helpers. Every timestamp becomes an exact instant (timestamptz). Every date or month used
    in reporting is taken in the reporting timezone explicitly, never by casting a timestamptz straight
    to a date, which would depend on the session timezone.
#}

{# EHR timestamps: local time with a UTC offset, e.g. 2026-03-08 01:37:25 -0500.
   strptime fails on any other format, so a malformed value stops the build instead of becoming null. #}
{% macro parse_ehr_timestamp(column) -%}
    strptime({{ column }}, '%Y-%m-%d %H:%M:%S %z')
{%- endmacro %}

{# UTC timestamps in ISO 8601 with a trailing Z: 2026-10-03T12:00:00Z (EHR _loaded_at), or with
   milliseconds, 2026-09-15T03:59:00.000Z (CRM). The parsed value is read as UTC. #}
{% macro parse_utc_timestamp(column, with_milliseconds=false) -%}
    {%- set fmt = '%Y-%m-%dT%H:%M:%S.%gZ' if with_milliseconds else '%Y-%m-%dT%H:%M:%SZ' -%}
    timezone('UTC', strptime({{ column }}, '{{ fmt }}'))
{%- endmacro %}

{# The calendar date, and the first day of the month, of an instant in the reporting timezone. #}
{% macro to_report_date(column) -%}
    cast(timezone('{{ var("report_tz") }}', {{ column }}) as date)
{%- endmacro %}

{% macro to_report_month(column) -%}
    cast(date_trunc('month', timezone('{{ var("report_tz") }}', {{ column }})) as date)
{%- endmacro %}

{# The moment the extracts were taken, as an instant. #}
{% macro extract_at() -%}
    cast('{{ var("extract_at") }}' as timestamptz)
{%- endmacro %}

{# The point in time the models reflect, as an instant. When the as_of variable is empty (the default)
   this is 'infinity', so a filter such as loaded_at <= as_of() keeps every row.
   The value is checked when the SQL is compiled, so a bad one stops any dbt command (a view would
   otherwise be created and fail only when queried). It must carry its UTC offset, so it can't be read
   in the session's timezone: 2026-10-03 12:00:00+00, 2026-10-03T08:00:00-04:00 or 2026-10-03T12:00:00Z. #}
{% macro as_of() -%}
    {%- set value = as_of_value() -%}
    {%- if value -%}
        cast('{{ value }}' as timestamptz)
    {%- else -%}
        cast('infinity' as timestamptz)
    {%- endif -%}
{%- endmacro %}

{# The as_of variable, checked: the timestamp text, or '' when it isn't set. #}
{% macro as_of_value() -%}
    {%- set value = var('as_of', '') | string | trim -%}
    {%- if value in ('', 'None') -%}
        {{ return('') }}
    {%- endif -%}
    {%- set pattern = '^[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?([+-][0-9]{2}(:?[0-9]{2})?|Z)$' -%}
    {%- if not modules.re.match(pattern, value) -%}
        {{ exceptions.raise_compiler_error(
            "Invalid as_of '" ~ value ~ "'. Give a timestamp with its UTC offset, e.g. 2026-10-03 12:00:00+00."
        ) }}
    {%- endif -%}
    {{ return(value) }}
{%- endmacro %}

{# as_of for display: the instant, or null when no cut-off is set. #}
{% macro as_of_or_null() -%}
    {%- if as_of_value() -%}
        {{ as_of() }}
    {%- else -%}
        cast(null as timestamptz)
    {%- endif -%}
{%- endmacro %}

{# "Now" for deciding whether an appointment is in the past: as_of, but never later than the extract,
   because no status was recorded after the extract moment. #}
{% macro status_known_at() -%}
    least({{ as_of() }}, {{ extract_at() }})
{%- endmacro %}
