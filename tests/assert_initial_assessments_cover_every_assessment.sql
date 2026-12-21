-- fct_initial_assessments must hold every initial assessment in fct_appointments, and nothing else, so
-- no assessment is lost in its joins. (Its unique test covers "at most once".)
-- Returns every appointment id found on one side only.

select
    coalesce(a.appointment_id, f.appointment_id) as appointment_id,
    a.appointment_id is null as only_in_fct_initial_assessments
from (
    select appointment_id
    from {{ ref('fct_appointments') }}
    where is_initial_assessment
) as a
full join {{ ref('fct_initial_assessments') }} as f
    on f.appointment_id = a.appointment_id
where a.appointment_id is null
    or f.appointment_id is null
