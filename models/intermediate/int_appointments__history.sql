-- Every loaded version of every appointment, with the out-of-order fix applied and the period each
-- version was current.
--
-- Each version is a snapshot of the appointment taken right after one event, and records one stage:
--   booking   no status, not deleted   (the event is the booking)
--   status    a status, not deleted    (a status was set or corrected)
--   deletion  deleted                  (the appointment was soft-deleted; the status is carried over)
-- Versions load 5 minutes to 7 hours after their event, so a later event's version can land first.
-- When that happens, the earlier stage's version arrives late. Taking the latest row then hides the
-- real state: a late booking row hides the status (246 appointments), and a late status row undoes
-- the deletion (3 appointments).
--
-- The fix: a version that records an earlier stage than one already loaded is a late arrival. It is
-- kept and flagged, but never becomes current. Every other version is current from the moment it
-- loads until the next one loads. Statuses are corrected in load order (tested).

with versions as (

    select * from {{ ref('stg_ehr__appointment_versions') }}

),

staged as (

    select
        *,
        case
            when deleted_at is not null then 'deletion'
            when status is not null then 'status'
            else 'booking'
        end as version_stage,
        case
            when deleted_at is not null then 3
            when status is not null then 2
            else 1
        end as stage_order,
        row_number() over (partition by appointment_id order by loaded_at) as version_number
    from versions

),

flagged as (

    select
        *,
        coalesce(
            stage_order < max(stage_order) over (
                partition by appointment_id
                order by loaded_at
                rows between unbounded preceding and 1 preceding
            ),
            false
        ) as is_late_arrival
    from staged

)

select
    appointment_id,
    version_number,
    version_stage,
    stage_order,
    is_late_arrival,
    -- When the version was current: from its load until the next version that isn't a late arrival
    -- loads. Null for late arrivals, which are never current; valid_to is null for the current version.
    case when not is_late_arrival then loaded_at end as valid_from,
    case
        when not is_late_arrival
            then lead(loaded_at) over (
                partition by appointment_id, is_late_arrival
                order by loaded_at
            )
    end as valid_to,
    client_id,
    appointment_type_id,
    is_group,
    start_at,
    start_report_date,
    start_report_month,
    booked_at,
    booked_report_date,
    booked_report_month,
    status,
    status_changed_at,
    deleted_at,
    loaded_at,
    is_deleted,
    is_loaded_after_extract,
    is_start_offset_outside_us
from flagged
