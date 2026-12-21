-- One row per appointment: its state as of the as_of variable (by default, after every row in the
-- file). The state is the version that was current at that moment in int_appointments__history, so
-- late arrivals never hide a status or undo a deletion.

with history as (

    select * from {{ ref('int_appointments__history') }}

),

-- Versions that had loaded by as_of.
loaded as (

    select * from history
    where loaded_at <= {{ as_of() }}

),

summary as (

    select
        appointment_id,
        count(*) as version_count,
        min(loaded_at) as first_loaded_at,
        -- The most recently loaded version is a late arrival, so taking the latest row (as both
        -- original queries do) shows the wrong state.
        arg_max(is_late_arrival, loaded_at) as is_out_of_order,
        -- More than one status was recorded, e.g. No-Show corrected to Occurred.
        count(distinct status) > 1 as is_status_corrected
    from loaded
    group by appointment_id

),

current_version as (

    select * from loaded
    where not is_late_arrival
        and (valid_to is null or valid_to > {{ as_of() }})

)

select
    v.appointment_id,
    v.client_id,
    v.appointment_type_id,
    v.is_group,
    v.start_at,
    v.start_report_date,
    v.start_report_month,
    v.booked_at,
    v.booked_report_date,
    v.booked_report_month,
    v.status,
    v.status_changed_at,
    v.deleted_at,
    v.is_deleted,
    v.version_stage,
    v.stage_order,
    v.version_number as current_version_number,
    s.version_count,
    v.loaded_at as current_version_loaded_at,
    s.first_loaded_at,
    s.is_out_of_order,
    s.is_status_corrected,
    v.is_loaded_after_extract,
    v.is_start_offset_outside_us
from current_version as v
join summary as s
    on s.appointment_id = v.appointment_id
