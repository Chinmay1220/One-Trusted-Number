-- The report month's first-appointment number under each open choice in the definition. Each row
-- changes one choice from the recommended definition (docs/definition.md) and leaves the rest as they
-- are, so it shows what that choice is worth. Like every mart, it reflects the as_of variable: build
-- with as_of set to see the numbers at a past moment, such as Finance's close.

with assessments as (

    select * from {{ ref('fct_initial_assessments') }}

),

month_assessments as (

    select * from assessments
    where start_report_month = date '{{ var("report_month") }}'

),

-- The recommended 1AC: completed assessments on accounts that count.
counted as (

    select * from month_assessments
    where counts_toward_1ac

),

-- The uncertain pairs, merged: both people take the lower person id. (The pairs don't overlap.)
pending_merges as (

    select
        greatest(a.person_id, b.person_id) as person_id,
        least(a.person_id, b.person_id) as merged_person_id
    from {{ ref('person_match_overrides') }} as o
    join {{ ref('int_clients__persons') }} as a
        on a.client_id = o.client_id_a
    join {{ ref('int_clients__persons') }} as b
        on b.client_id = o.client_id_b
    where o.decision = 'pending'

),

-- Each person's first completed visit of any type, on accounts that count.
first_visits as (

    select
        a.person_id,
        min(a.start_at) as first_visit_at
    from {{ ref('fct_appointments') }} as a
    join {{ ref('dim_clients') }} as c
        on c.client_id = a.client_id
    where a.is_completed
        and not c.is_excluded_from_metrics
    group by a.person_id

),

options as (

    -- 1. Which number is the headline.
    select
        1 as decision_order,
        'Headline number' as decision,
        1 as option_order,
        '1AC: completed initial assessments, counted on the start' as option,
        true as is_recommended,
        '1AC' as metric,
        (select count(distinct person_id) from counted) as first_appointments
    union all
    select
        1, 'Headline number', 2,
        '1AB: initial assessments booked, counted on the booking date', false, '1AB',
        (
            select count(distinct person_id) from assessments
            where counts_toward_1ab
                and booked_report_month = date '{{ var("report_month") }}'
        )

    -- 2. What a first appointment is.
    union all
    select
        2, 'What counts as a first appointment', 1,
        'A completed initial assessment (type 101 or 102)', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        2, 'What counts as a first appointment', 2,
        'The person''s first completed visit of any type', false, '1AC',
        (
            select count(*) from first_visits
            where {{ to_report_month('first_visit_at') }} = date '{{ var("report_month") }}'
        )

    -- 3. Returning clients and repeat assessments.
    union all
    select
        3, 'Returning clients', 1,
        'Count them: type 102, and assessments after an earlier visit', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        3, 'Returning clients', 2,
        'Leave out type 102 (returning client)', false, '1AC',
        (select count(distinct person_id) from counted where not is_returning_client_assessment)
    union all
    select
        3, 'Returning clients', 3,
        'Only each person''s first completed assessment', false, '1AC',
        (select count(distinct person_id) from counted where is_first_completed_assessment)
    union all
    select
        3, 'Returning clients', 4,
        'New clients only: type 101 with no earlier completed visit', false, '1AC',
        (select count(distinct person_id) from counted where is_new_client)

    -- 4. What is counted: people or accounts.
    union all
    select
        4, 'Counting unit', 1,
        'People: duplicate accounts count once', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        4, 'Counting unit', 2,
        'EHR accounts', false, '1AC',
        (select count(distinct client_id) from counted)
    union all
    select
        4, 'Counting unit', 3,
        'People, with the uncertain pairs merged', false, '1AC',
        (
            select count(distinct coalesce(m.merged_person_id, c.person_id))
            from counted as c
            left join pending_merges as m
                on m.person_id = c.person_id
        )

    -- 5. Which accounts are left out.
    union all
    select
        5, 'Accounts left out', 1,
        'Leave out test, internal and deleted accounts', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        5, 'Accounts left out', 2,
        'Keep deleted accounts', false, '1AC',
        (
            select count(distinct person_id) from month_assessments
            where status is not distinct from 'Occurred'
                and not is_deleted
                and not is_internal_account
        )
    union all
    select
        5, 'Accounts left out', 3,
        'Keep test and internal accounts', false, '1AC',
        (
            select count(distinct person_id) from month_assessments
            where status is not distinct from 'Occurred'
                and not is_deleted
                and not is_client_deleted
        )
    union all
    select
        5, 'Accounts left out', 4,
        'Keep every account', false, '1AC',
        (
            select count(distinct person_id) from month_assessments
            where status is not distinct from 'Occurred'
                and not is_deleted
        )

    -- 6. Whether a CRM contact is needed.
    union all
    select
        6, 'CRM contact', 1,
        'Not required', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        6, 'CRM contact', 2,
        'Required: one of the person''s accounts has a live CRM contact', false, '1AC',
        (select count(distinct person_id) from counted where person_has_crm_contact)

    -- 7. Deleted appointments.
    union all
    select
        7, 'Deleted appointments', 1,
        'Leave them out', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        7, 'Deleted appointments', 2,
        'Count them when marked Occurred', false, '1AC',
        (
            select count(distinct person_id) from month_assessments
            where status is not distinct from 'Occurred'
                and client_exclusion_reason is null
        )

    -- 8. Assessments whose outcome isn't recorded yet.
    union all
    select
        8, 'Assessments still awaiting a status', 1,
        'Not counted until a status is recorded', true, '1AC',
        (select count(distinct person_id) from counted)
    union all
    select
        8, 'Assessments still awaiting a status', 2,
        'Counted as completed: the most the number could rise', false, '1AC',
        (
            select count(distinct person_id) from month_assessments
            where counts_toward_1ac
                or (is_awaiting_status and client_exclusion_reason is null)
        )

)

select
    date '{{ var("report_month") }}' as report_month,
    decision_order,
    decision,
    option_order,
    option,
    is_recommended,
    metric,
    first_appointments,
    first_appointments
        - max(first_appointments) filter (where is_recommended) over (partition by decision_order)
        as change_from_recommended,
    {{ as_of_or_null() }} as as_of
from options
order by decision_order, option_order
