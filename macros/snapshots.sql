{# Helpers for the snapshots in snapshots/. #}

{# The time the snapshots of the delivered files date their versions with: the moment of the extract the
   data came from, not the clock of the machine running dbt.

   dbt-duckdb's own snapshot time is the current time, so the same files would give a different history
   on every machine and every day, and rebuilding the database would start the history again. Dated by
   extract_at, the history of a file depends only on its deliveries: the same files always give the same
   snapshot, and replaying the archived deliveries in order rebuilds it exactly.

   This replaces dbt-duckdb's duckdb__snapshot_get_time, which dbt uses only in snapshots. It makes
   extract_at part of every delivery: set it to the new extract's moment before building with new files.
   refuse_changes_under_an_old_extract stops a changed delivery that comes with an old one.
   snp_first_appointments_monthly doesn't use it: it dates its versions by the build that recorded them. #}
{% macro duckdb__snapshot_get_time() -%}
    {{ extract_at() }}
{%- endmacro %}


{# The columns snp_first_appointments_monthly compares: the counts and is_month_complete. Not
   data_loaded_through, which moves with every delivery and would give every month a new version each
   time, nor as_of or recorded_at. #}
{% macro monthly_snapshot_columns() -%}
    {{ return([
        'first_appointments_completed', 'new_client_first_appointments',
        'returning_client_first_appointments', 'first_appointments_booked',
        'assessments_awaiting_status', 'excluded_test_or_internal_assessments',
        'excluded_deleted_account_assessments', 'excluded_deleted_appointment_assessments',
        'is_month_complete',
    ]) }}
{%- endmacro %}


{# The records where a snapshot's current versions and the latest data disagree, as (record, problem)
   rows with keys only, never other values: in the latest data but not current in the snapshot (new or
   changed), or current in the snapshot but not in the latest data (changed, or dropped without being
   marked deleted). The latest data is the delivered file, or for the monthly snapshot the monthly
   mart. columns defaults to every column of the latest data. marks_deletions: the snapshot keeps a
   version with dbt_is_deleted = 'True' for a record the latest data dropped. #}
{% macro snapshot_differences(snapshot, delivery, key, columns=none, marks_deletions=true) -%}
    {%- if columns is none -%}
        {%- set columns = get_columns_in_query('select * from ' ~ delivery) if execute else [key] -%}
    {%- endif -%}
    {%- set column_list = columns | join(', ') -%}
    {%- set current_versions -%}
        dbt_valid_to is null{% if marks_deletions %} and dbt_is_deleted = 'False'{% endif %}
    {%- endset -%}
    select cast({{ key }} as varchar) as record, 'in the latest data, not current in the snapshot' as problem
    from (
        select {{ column_list }} from {{ delivery }}
        except all
        select {{ column_list }} from {{ snapshot }} where {{ current_versions }}
    )
    union all
    select cast({{ key }} as varchar) as record, 'current in the snapshot, not in the latest data' as problem
    from (
        select {{ column_list }} from {{ snapshot }} where {{ current_versions }}
        except all
        select {{ column_list }} from {{ delivery }}
    )
{%- endmacro %}


{# Stops a snapshot of a delivered file before it records a changed delivery that isn't dated later than
   its latest version: new files came without a new extract_at, or deliveries are being replayed out of
   order. Either way the changes would be dated at the wrong delivery, and nothing could tell afterwards.
   A rebuild with the same files records nothing, so it passes. Called in the snapshot's SQL, so it runs
   just before the snapshot does; it adds no SQL. #}
{% macro refuse_changes_under_an_old_extract(delivery, key, marks_deletions=true) -%}
    {%- if execute -%}
        {%- set existing = adapter.get_relation(this.database, this.schema, this.identifier) -%}
        {%- if existing is not none -%}
            {%- set not_later = run_query(
                'select max(dbt_valid_from) >= ' ~ extract_at() ~ ' from ' ~ existing
            ).columns[0].values()[0] -%}
            {%- if not_later -%}
                {%- set columns = get_columns_in_query('select * from ' ~ delivery) -%}
                {%- set kept = adapter.get_columns_in_relation(existing) | map(attribute='name') | list -%}
                {%- set new_columns = columns | reject('in', kept) | list -%}
                {%- if new_columns -%}
                    {%- set change = 'new columns: ' ~ (new_columns | join(', ')) -%}
                {%- else -%}
                    {%- set changed = run_query(
                        'select count(*) from (' ~ snapshot_differences(existing, delivery, key, columns, marks_deletions) ~ ')'
                    ).columns[0].values()[0] -%}
                    {%- set change = (changed ~ ' records differ from the snapshot') if changed > 0 else '' -%}
                {%- endif -%}
                {%- if change -%}
                    {{ exceptions.raise_compiler_error(
                        this.identifier ~ ": this delivery changes the data (" ~ change ~ "), but extract_at ("
                        ~ var('extract_at') ~ ") isn't later than the snapshot's latest version. Set extract_at"
                        ~ " to the new delivery's extract moment, or replay deliveries in the order they were"
                        ~ " extracted."
                    ) }}
                {%- endif -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}
{%- endmacro %}
