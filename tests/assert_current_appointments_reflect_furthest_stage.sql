-- An appointment's current state must be the furthest stage loaded by as_of: never an empty status when
-- a status had loaded, never not-deleted when a deletion had loaded.
-- Returns every current appointment that sits at an earlier stage than one already loaded.

with furthest as (

    select
        appointment_id,
        max(stage_order) as furthest_stage_order
    from {{ ref('int_appointments__history') }}
    where loaded_at <= {{ as_of() }}
    group by appointment_id

)

select
    c.appointment_id,
    c.version_stage,
    c.stage_order,
    f.furthest_stage_order
from {{ ref('int_appointments__current') }} as c
join furthest as f
    on f.appointment_id = c.appointment_id
where c.stage_order <> f.furthest_stage_order
