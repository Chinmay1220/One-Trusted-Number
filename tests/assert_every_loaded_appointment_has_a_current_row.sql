-- Every appointment with a version loaded by as_of must have a current row, so the current-state rule
-- never loses an appointment. (The unique test on int_appointments__current covers "at most one".)
-- Returns every loaded appointment without a current row.

select distinct h.appointment_id
from {{ ref('int_appointments__history') }} as h
left join {{ ref('int_appointments__current') }} as c
    on c.appointment_id = h.appointment_id
where h.loaded_at <= {{ as_of() }}
    and c.appointment_id is null
