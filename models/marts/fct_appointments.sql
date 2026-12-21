-- One row per appointment, in its state as of the as_of variable, with its type, its person and the
-- flags other metrics need. Built on int_appointments__current, so late-arriving rows never hide a
-- status or undo a deletion.

with appointments as (

    select * from {{ ref('int_appointments__current') }}

),

types as (

    select * from {{ ref('stg_ehr__appointment_types') }}

),

persons as (

    select * from {{ ref('int_clients__persons') }}

)

select
    a.appointment_id,
    a.client_id,
    p.person_id,
    a.appointment_type_id,
    t.appointment_type_name,
    t.cpt_category,
    t.is_billable,
    a.is_group,
    t.is_initial_assessment,
    t.is_returning_client_assessment,
    a.start_at,
    a.start_report_date,
    a.start_report_month,
    a.booked_at,
    a.booked_report_date,
    a.booked_report_month,
    a.status,
    a.status_changed_at,
    a.deleted_at,
    a.is_deleted,
    -- A visit that happened: status Occurred, and not deleted.
    coalesce(a.status = 'Occurred', false) and not a.is_deleted as is_completed,
    -- Started before the status could be known, and still has no status.
    a.status is null
        and not a.is_deleted
        and a.start_at < {{ status_known_at() }} as is_awaiting_status,
    a.is_out_of_order,
    a.is_status_corrected,
    a.version_count,
    a.is_loaded_after_extract,
    a.is_start_offset_outside_us
from appointments as a
join types as t
    on t.appointment_type_id = a.appointment_type_id
join persons as p
    on p.client_id = a.client_id
