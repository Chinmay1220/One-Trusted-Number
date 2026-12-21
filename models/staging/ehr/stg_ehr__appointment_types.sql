-- One row per appointment type, typed, with flags for the initial assessment types.

select
    id as appointment_type_id,
    name as appointment_type_name,
    nullif(trim(cpt_category), '') as cpt_category,
    cast(is_billable as boolean) as is_billable,
    cast(is_group as boolean) as is_group,
    -- 'initial_assessment' marks a first (intake) assessment. It covers both 101 (Initial Assessment)
    -- and 102 (Initial Assessment - Returning Client), so 102 gets its own flag.
    coalesce(cpt_category = 'initial_assessment', false) as is_initial_assessment,
    id = '102' as is_returning_client_assessment
from {{ source('ehr', 'ehr_appointment_types') }}
