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
