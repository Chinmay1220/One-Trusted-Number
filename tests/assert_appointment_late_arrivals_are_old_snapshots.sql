-- The current-state rule ignores late arrivals, which is only right when each one is an old snapshot
-- that loaded late: the booking row arriving after the status row, or the status row from before a
-- deletion arriving after the deletion. Two patterns would mean a real reversal instead (a status
-- cleared, a deleted appointment restored), which the rule would wrongly ignore:
--   - the late version repeats a version already loaded, so it records a new event;
--   - the late version is a status set after the deletion it arrived after.
-- Returns every late arrival that matches either pattern.

with history as (

    select * from {{ ref('int_appointments__history') }}

),

late as (

    select * from history
    where is_late_arrival

),

repeats_an_earlier_version as (

    select
        late.appointment_id,
        late.version_number,
        'repeats an earlier version' as problem
    from late
    join history as earlier
        on earlier.appointment_id = late.appointment_id
        and earlier.loaded_at < late.loaded_at
        and earlier.version_stage = late.version_stage
        and earlier.status is not distinct from late.status
        and earlier.status_changed_at is not distinct from late.status_changed_at

),

status_set_after_deletion as (

    select
        late.appointment_id,
        late.version_number,
        'status set after the deletion' as problem
    from late
    join history as deletion
        on deletion.appointment_id = late.appointment_id
        and deletion.loaded_at < late.loaded_at
        and deletion.version_stage = 'deletion'
    where late.version_stage = 'status'
        and late.status_changed_at > deletion.deleted_at

)

select * from repeats_an_earlier_version
union all
select * from status_set_after_deletion
