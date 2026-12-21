-- Statuses must load in the order they were set. The current-state rule orders versions of the same
-- stage by load time, so a status loaded after a newer one would wrongly become current.
-- Returns every version (late arrivals aside) whose status was set before the previous version's.

with status_versions as (

    select
        appointment_id,
        version_number,
        status,
        status_changed_at,
        lag(status_changed_at) over (
            partition by appointment_id
            order by loaded_at
        ) as previous_status_changed_at
    from {{ ref('int_appointments__history') }}
    where status is not null
        and not is_late_arrival

)

select *
from status_versions
where status_changed_at < previous_status_changed_at
