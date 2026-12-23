-- The monthly numbers as each build recorded them: a month gets a new version whenever its numbers
-- change. September's preliminary number at the close and its final number at the next close both stay
-- here as they were, even if the definition changes later. Rebuilding with the files gives today's
-- logic, not what was reported, so this is the one table that can't be rebuilt: back it up.
--
-- * Only the counts and is_month_complete are compared (monthly_snapshot_columns, in
--   macros/snapshots.sql).
-- * Versions are dated by the build that recorded them (recorded_at), not by the extract: a change of
--   definition changes the numbers with no new delivery, and must still get its own date.
-- * A build with as_of is a what-if view of the past, so it records nothing.

{% snapshot snp_first_appointments_monthly %}

{{
    config(
        unique_key='month',
        strategy='check',
        check_cols=monthly_snapshot_columns(),
        updated_at='recorded_at',
    )
}}

-- Recorded only after the snapshots of the delivered files accept the delivery: numbers built from
-- files they refused (an old extract_at, or deliveries out of order) don't enter the history.
-- depends_on: {{ ref('snp_ehr_clients') }}
-- depends_on: {{ ref('snp_ehr_appointment_types') }}
select *, current_timestamp as recorded_at
from {{ ref('first_appointments_monthly') }}
{% if as_of_value() %}
where false
{% endif %}

{% endsnapshot %}
