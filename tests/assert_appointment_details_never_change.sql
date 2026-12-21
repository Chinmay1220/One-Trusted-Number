-- An appointment's client, type, group flag, start and booking time are the same in every version.
-- The models take them from the version current at as_of. If they changed between versions, the state
-- at Finance's close and the latest state could put one appointment in different months or under
-- different clients, which would need a decision first.
-- Returns every appointment whose details differ between versions.

select
    appointment_id,
    count(distinct client_id) as client_ids,
    count(distinct appointment_type_id) as appointment_type_ids,
    count(distinct is_group) as group_flags,
    count(distinct start_at) as starts,
    count(distinct booked_at) as booking_times
from {{ ref('int_appointments__history') }}
group by appointment_id
having count(distinct client_id) > 1
    or count(distinct appointment_type_id) > 1
    or count(distinct is_group) > 1
    or count(distinct start_at) > 1
    or count(distinct booked_at) > 1
