-- One row per loaded version of an appointment: the EHR load log, typed and cleaned.
-- Exact duplicate rows are removed; every other row is kept, flagged where it has a known problem.
-- Each appointment's current state is rebuilt from these versions in the intermediate layer.

with source as (

    select * from {{ source('ehr', 'ehr_appointments') }}

),

-- The log repeats some rows exactly: same appointment, same load time, same values. The copies carry
-- no information, so keep one of each.
deduplicated as (

    select distinct * from source

),

cleaned as (

    select
        id as appointment_id,
        client_id,
        appointment_type_id,
        cast(is_group as boolean) as is_group,
        {{ parse_ehr_timestamp('start') }} as start_at,
        {{ parse_ehr_timestamp('created_at') }} as booked_at,
        nullif(trim(status), '') as status,
        {{ parse_ehr_timestamp('status_changed_at') }} as status_changed_at,
        {{ parse_ehr_timestamp('deleted_at') }} as deleted_at,
        {{ parse_utc_timestamp('_loaded_at') }} as loaded_at,
        -- US offsets are all negative. A positive one (e.g. +0600, Dhaka) means the start was recorded
        -- in a timezone outside the US.
        starts_with(right(start, 5), '+') as is_start_offset_outside_us
    from deduplicated

)

select
    appointment_id,
    client_id,
    appointment_type_id,
    is_group,
    start_at,
    {{ to_report_date('start_at') }} as start_report_date,
    {{ to_report_month('start_at') }} as start_report_month,
    booked_at,
    {{ to_report_date('booked_at') }} as booked_report_date,
    {{ to_report_month('booked_at') }} as booked_report_month,
    status,
    status_changed_at,
    deleted_at,
    loaded_at,
    deleted_at is not null as is_deleted,
    loaded_at > {{ extract_at() }} as is_loaded_after_extract,
    is_start_offset_outside_us
from cleaned
