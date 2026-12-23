-- After a build, each snapshot's current versions are exactly the latest data: every row of the
-- delivered file appears once, unchanged, and every account or type the file dropped is marked deleted.
-- For the monthly snapshot the latest data is first_appointments_monthly, unless the build ran with
-- as_of: a what-if build of the past records nothing, so there's nothing to compare.
-- Returns record keys only, never personal data.

{{ snapshot_differences(ref('snp_ehr_clients'), source('ehr', 'ehr_clients'), 'id') }}

union all

{{ snapshot_differences(ref('snp_ehr_appointment_types'), source('ehr', 'ehr_appointment_types'), 'id') }}

union all

select * from (
    {{ snapshot_differences(
        ref('snp_first_appointments_monthly'), ref('first_appointments_monthly'), 'month',
        columns=['month'] + monthly_snapshot_columns(),
        marks_deletions=false,
    ) }}
)
where {{ 'false' if as_of_value() else 'true' }}
