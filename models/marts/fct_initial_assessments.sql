-- One row per initial assessment (types 101 and 102), in any status, as of the as_of variable, with
-- every flag a definition of "first appointments" needs.
--
-- The proposed definition lives in three flags, to be confirmed in step 7:
--   counts_toward_1ac  completed (Occurred, not deleted), on an account that isn't test, internal or
--                      deleted. Counted on the start date.
--   counts_toward_1ab  not deleted, on such an account, whatever its status: a booking is a booking
--                      even if it's later cancelled. Counted on the booking date.
--   is_new_client      type 101, and the person had no completed visit of any type before it, on any
--                      of their accounts.
-- The other flags let each open choice be tried as a filter: returning-client assessments, people or
-- accounts, CRM contact required or not, first assessment only, and which accounts to leave out.

with appointments as (

    select * from {{ ref('fct_appointments') }}

),

clients as (

    select * from {{ ref('dim_clients') }}

),

-- When each person first had a completed visit of any type, on any of their accounts.
first_visits as (

    select
        person_id,
        min(start_at) as first_completed_visit_at
    from appointments
    where is_completed
    group by person_id

),

assessments as (

    select
        a.*,
        -- Position among the person's completed assessments, earliest first.
        case
            when a.is_completed
                then row_number() over (
                    partition by a.person_id, a.is_completed
                    order by a.start_at, a.appointment_id
                )
        end as completed_assessment_number
    from appointments as a
    where a.is_initial_assessment

),

flagged as (

    select
        s.appointment_id,
        s.client_id,
        s.person_id,
        s.appointment_type_id,
        s.is_returning_client_assessment,
        s.start_at,
        s.start_report_date,
        s.start_report_month,
        s.booked_at,
        s.booked_report_date,
        s.booked_report_month,
        s.status,
        s.status_changed_at,
        s.is_deleted,
        s.is_completed,
        s.is_awaiting_status,
        s.is_out_of_order,
        s.is_status_corrected,
        s.is_loaded_after_extract,
        s.is_start_offset_outside_us,
        c.is_test_account,
        c.is_internal_account,
        c.is_deleted as is_client_deleted,
        c.exclusion_reason as client_exclusion_reason,
        c.person_account_count,
        c.has_pending_match,
        c.person_has_crm_contact,
        coalesce(v.first_completed_visit_at < s.start_at, false) as has_earlier_completed_visit,
        coalesce(s.completed_assessment_number = 1, false) as is_first_completed_assessment
    from assessments as s
    join clients as c
        on c.client_id = s.client_id
    left join first_visits as v
        on v.person_id = s.person_id

)

select
    *,
    not is_returning_client_assessment and not has_earlier_completed_visit as is_new_client,
    -- Why an assessment doesn't count toward 1AC: the first reason that applies.
    case
        when status is distinct from 'Occurred' then 'not completed'
        when client_exclusion_reason is not null then client_exclusion_reason
        when is_deleted then 'appointment deleted'
    end as excluded_from_1ac_reason,
    status is not distinct from 'Occurred'
        and client_exclusion_reason is null
        and not is_deleted as counts_toward_1ac,
    -- Why an assessment doesn't count toward 1AB: the first reason that applies.
    case
        when client_exclusion_reason is not null then client_exclusion_reason
        when is_deleted then 'appointment deleted'
    end as excluded_from_1ab_reason,
    client_exclusion_reason is null and not is_deleted as counts_toward_1ab
from flagged
