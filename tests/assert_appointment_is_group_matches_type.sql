-- An appointment's is_group flag must match its type's. Marketing's query relies on the appointment's
-- own flag to leave out group sessions, so a mismatch would change who counts.
-- Returns every appointment version whose flag disagrees with its type.

select
    v.appointment_id,
    v.loaded_at,
    v.appointment_type_id,
    v.is_group,
    t.is_group as type_is_group
from {{ ref('stg_ehr__appointment_versions') }} as v
join {{ ref('stg_ehr__appointment_types') }} as t
    on t.appointment_type_id = v.appointment_type_id
where v.is_group <> t.is_group
