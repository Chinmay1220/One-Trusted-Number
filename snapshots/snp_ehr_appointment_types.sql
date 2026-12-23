-- History of the appointment-types lookup, one version for each change between deliveries: a type's
-- name, category or billable flag decides what counts as an initial assessment, so a change to it
-- must be visible later. Each delivery is a full copy of the 8 types.
-- Same settings as snp_ehr_clients: the raw file, every column compared, a dropped type marked
-- deleted, and versions dated by the delivery's extract moment.

{% snapshot snp_ehr_appointment_types %}

{{
    config(
        unique_key='id',
        strategy='check',
        check_cols='all',
        hard_deletes='new_record',
    )
}}

{{ refuse_changes_under_an_old_extract(source('ehr', 'ehr_appointment_types'), 'id') }}

-- Recorded only after the delivery passes the staging checks.
-- depends_on: {{ ref('stg_ehr__appointment_types') }}
select * from {{ source('ehr', 'ehr_appointment_types') }}

{% endsnapshot %}
