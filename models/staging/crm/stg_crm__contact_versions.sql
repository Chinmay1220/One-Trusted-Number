-- One row per contact per CRM export: the full export (2026-09-14) and the incremental export,
-- combined with an explicit column list. The incremental export names the EHR link ehr_patient_id;
-- it is mapped to ehr_client_id here, so no link is lost. Each contact's latest version is picked in
-- the intermediate layer.

with full_export as (

    select
        id, first_name, last_name, emails, phones,
        ehr_client_id,
        external_id, created_at, updated_at, deleted_at,
        'full' as export_name
    from {{ source('crm', 'crm_contacts_full') }}

),

incremental_export as (

    select
        id, first_name, last_name, emails, phones,
        ehr_patient_id as ehr_client_id,
        external_id, created_at, updated_at, deleted_at,
        'incremental' as export_name
    from {{ source('crm', 'crm_contacts_incremental') }}

),

unioned as (

    select * from full_export
    union all
    select * from incremental_export

),

cleaned as (

    select
        id as contact_id,
        export_name,
        first_name,
        last_name,
        coalesce(
            list_transform(
                from_json(emails, '[{"type": "VARCHAR", "email": "VARCHAR"}]'),
                lambda e: lower(trim(e.email))
            ),
            []
        ) as emails,
        coalesce(
            list_transform(
                from_json(phones, '[{"type": "VARCHAR", "phone": "VARCHAR"}]'),
                lambda p: trim(p.phone)
            ),
            []
        ) as phones,
        nullif(trim(ehr_client_id), '') as ehr_client_id,
        external_id,
        {{ parse_utc_timestamp('created_at', with_milliseconds=true) }} as created_at,
        {{ parse_utc_timestamp('updated_at', with_milliseconds=true) }} as updated_at,
        {{ parse_utc_timestamp('deleted_at', with_milliseconds=true) }} as deleted_at
    from unioned

)

select
    contact_id,
    export_name,
    first_name,
    last_name,
    emails,
    emails[1] as primary_email,
    phones,
    phones[1] as primary_phone,
    ehr_client_id,
    external_id,
    created_at,
    updated_at,
    deleted_at,
    ehr_client_id is not null as is_linked,
    deleted_at is not null as is_deleted,
    len(emails) = 0 and len(phones) = 0 as has_no_email_or_phone,
    len(list_filter(emails, lambda e: e like '%@clinic.internal')) > 0 as has_internal_email,
    created_at > {{ extract_at() }} as is_created_after_extract
from cleaned
