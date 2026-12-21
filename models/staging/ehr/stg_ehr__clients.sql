-- One row per EHR client account, typed and cleaned, with flags for the known problems.
-- Nothing is dropped: problem accounts stay in, flagged.

with source as (

    select * from {{ source('ehr', 'ehr_clients') }}

),

cleaned as (

    select
        id as client_id,
        first_name,
        last_name,
        cast(dob as date) as date_of_birth,
        lower(trim(email)) as email,
        split_part(lower(trim(email)), '@', 2) as email_domain,
        phone_number as phone_raw,
        {{ normalize_phone('phone_number') }} as phone,
        {{ phone_extension('phone_number') }} as phone_extension,
        nullif(trim(timezone), '') as timezone,
        {{ parse_ehr_timestamp('created_at') }} as created_at,
        {{ parse_ehr_timestamp('updated_at') }} as updated_at,
        {{ parse_ehr_timestamp('archived_at') }} as archived_at,
        {{ parse_ehr_timestamp('deleted_at') }} as deleted_at
    from source

)

select
    *,
    -- Internal accounts use the clinic's own domain; test accounts are the ops-testing+N@ subset.
    email_domain = 'clinic.internal' as is_internal_account,
    email like 'ops-testing+%@clinic.internal' as is_test_account,
    deleted_at is not null as is_deleted,
    archived_at is not null as is_archived,
    -- Archive dates stamped at the extract moment were set in bulk, not when the client left.
    coalesce(archived_at = {{ extract_at() }}, false) as is_archived_at_extract,
    created_at > {{ extract_at() }} as is_created_after_extract,
    timezone is null as is_timezone_missing,
    coalesce(timezone not like 'America/%' and timezone <> 'Pacific/Honolulu', false)
        as is_timezone_outside_north_america
from cleaned
