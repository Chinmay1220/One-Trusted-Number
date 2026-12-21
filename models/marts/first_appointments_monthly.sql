-- One row per calendar month in the reporting timezone (America/New_York): the first-appointment
-- numbers as of the as_of variable. The headline counts are distinct people, taken from
-- fct_initial_assessments under the definition in docs/definition.md: 1AC, split into new and returning
-- clients, and 1AB. The exclusion counts are completed assessments, so they show what each filter
-- removed.

with assessments as (

    select * from {{ ref('fct_initial_assessments') }}

),

-- Every month from the first assessment start or booking to the last, so no month is missing.
bounds as (

    select
        least(min(start_report_month), min(booked_report_month)) as first_month,
        greatest(max(start_report_month), max(booked_report_month)) as last_month
    from assessments

),

months as (

    select cast(unnest(generate_series(first_month, last_month, interval 1 month)) as date) as month
    from bounds

),

-- Counted on the start date.
by_start_month as (

    select
        start_report_month as month,
        count(distinct person_id) filter (where counts_toward_1ac) as first_appointments_completed,
        count(distinct person_id) filter (where counts_toward_1ac and is_new_client)
            as new_client_first_appointments,
        count(*) filter (where is_awaiting_status and client_exclusion_reason is null)
            as assessments_awaiting_status,
        count(*) filter (where excluded_from_1ac_reason in ('test account', 'internal account'))
            as excluded_test_or_internal_assessments,
        count(*) filter (where excluded_from_1ac_reason = 'deleted account')
            as excluded_deleted_account_assessments,
        count(*) filter (where excluded_from_1ac_reason = 'appointment deleted')
            as excluded_deleted_appointment_assessments
    from assessments
    group by start_report_month

),

-- Counted on the booking date.
by_booked_month as (

    select
        booked_report_month as month,
        count(distinct person_id) filter (where counts_toward_1ab) as first_appointments_booked
    from assessments
    group by booked_report_month

),

freshness as (

    select max(loaded_at) as data_loaded_through
    from {{ ref('int_appointments__history') }}
    where loaded_at <= {{ as_of() }}

)

select
    m.month,
    coalesce(s.first_appointments_completed, 0) as first_appointments_completed,
    coalesce(s.new_client_first_appointments, 0) as new_client_first_appointments,
    -- Everyone else counted: a type 102 assessment, or a completed visit before it.
    coalesce(s.first_appointments_completed, 0) - coalesce(s.new_client_first_appointments, 0)
        as returning_client_first_appointments,
    coalesce(b.first_appointments_booked, 0) as first_appointments_booked,
    coalesce(s.assessments_awaiting_status, 0) as assessments_awaiting_status,
    coalesce(s.excluded_test_or_internal_assessments, 0) as excluded_test_or_internal_assessments,
    coalesce(s.excluded_deleted_account_assessments, 0) as excluded_deleted_account_assessments,
    coalesce(s.excluded_deleted_appointment_assessments, 0) as excluded_deleted_appointment_assessments,
    -- The month's end, at midnight in the reporting timezone, came before statuses stop being known.
    timezone('{{ var("report_tz") }}', cast(m.month + interval 1 month as timestamp))
        <= {{ status_known_at() }} as is_month_complete,
    {{ as_of_or_null() }} as as_of,
    f.data_loaded_through
from months as m
left join by_start_month as s
    on s.month = m.month
left join by_booked_month as b
    on b.month = m.month
cross join freshness as f
