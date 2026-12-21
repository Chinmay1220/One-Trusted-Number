-- Who is counted after each step of the two reconciliation bridges (rpt_reconciliation_steps), from
-- each team's original query to the definition in docs/definition.md. One row per bridge, step and
-- counted member: a CRM contact, an EHR account or a person, depending on the step's unit, with the
-- person behind it.
--
-- Both bridges explain September 2026, the month the original queries report. Finance's query cut its
-- data at its close, and Marketing's used every row, so the populations are rebuilt here at those
-- fixed moments. They use only inputs that don't depend on the as_of variable (the full appointment
-- history, staging and the persons model), so the bridges are the same whatever as_of a build uses.
--
-- Step 0 of each bridge re-implements the original query on these inputs. A test checks that it counts
-- exactly the same accounts or contacts as the query itself (baseline_finance_clients,
-- baseline_marketing_contacts), so each later step changes only what it says.

{% set query_month = "date '" ~ var('queries_month') ~ "'" %}
{% set close_at = "cast('" ~ var('finance_close_at') ~ "' as timestamptz)" %}

with steps as (

    select bridge, step_order, step
    from {{ ref('rpt_reconciliation_steps') }}

),

versions as (

    select * from {{ ref('int_appointments__history') }}

),

assessment_types as (

    select appointment_type_id
    from {{ ref('stg_ehr__appointment_types') }}
    where is_initial_assessment

),

-- Every EHR account with its person, whether it's a test or internal account, and when it was deleted.
accounts as (

    select
        c.client_id,
        p.person_id,
        c.is_internal_account,
        c.deleted_at
    from {{ ref('stg_ehr__clients') }} as c
    left join {{ ref('int_clients__persons') }} as p
        on p.client_id = c.client_id

),

-- Four ways to read the appointment log.
-- How Finance's query reads it: each appointment's latest row loaded by the close.
latest_row_at_close as (

    select * from versions
    where loaded_at <= {{ close_at }}
    qualify row_number() over (partition by appointment_id order by loaded_at desc) = 1

),

-- How Marketing's query reads it: each appointment's latest row loaded, from every row.
latest_row as (

    select * from versions
    qualify row_number() over (partition by appointment_id order by loaded_at desc) = 1

),

-- How the models read it at the close: the furthest stage loaded by then, as int_appointments__current
-- does with as_of at the close. A late-arriving row is never current.
current_at_close as (

    select * from versions
    where not is_late_arrival
        and valid_from <= {{ close_at }}
        and (valid_to is null or valid_to > {{ close_at }})

),

-- How the models read it from every row.
current_state as (

    select * from versions
    where not is_late_arrival
        and valid_to is null

),

-- Completed initial assessments (status Occurred, not deleted) under each reading, with their account.
finance_query_assessments as (

    select
        a.client_id,
        a.start_at,
        a.start_report_month,
        ac.person_id,
        ac.is_internal_account,
        ac.deleted_at as client_deleted_at
    from latest_row_at_close as a
    join assessment_types as t
        on t.appointment_type_id = a.appointment_type_id
    left join accounts as ac
        on ac.client_id = a.client_id
    where a.status = 'Occurred'
        and a.deleted_at is null

),

assessments_at_close as (

    select
        a.client_id,
        a.start_report_month,
        ac.person_id,
        ac.is_internal_account,
        ac.deleted_at as client_deleted_at
    from current_at_close as a
    join assessment_types as t
        on t.appointment_type_id = a.appointment_type_id
    left join accounts as ac
        on ac.client_id = a.client_id
    where a.status = 'Occurred'
        and a.deleted_at is null

),

assessments_now as (

    select
        a.client_id,
        a.start_report_month,
        ac.person_id,
        ac.is_internal_account,
        ac.deleted_at as client_deleted_at
    from current_state as a
    join assessment_types as t
        on t.appointment_type_id = a.appointment_type_id
    left join accounts as ac
        on ac.client_id = a.client_id
    where a.status = 'Occurred'
        and a.deleted_at is null

),

-- Finance's bridge. Accounts until step 4, people from then on.
finance_0 as (

    -- Finance's query: September in UTC.
    select distinct client_id as member_id, person_id
    from finance_query_assessments
    where cast(date_trunc('month', timezone('UTC', start_at)) as date) = {{ query_month }}

),

finance_1 as (

    select distinct client_id as member_id, person_id
    from finance_query_assessments
    where start_report_month = {{ query_month }}

),

finance_2 as (

    select distinct client_id as member_id, person_id
    from assessments_at_close
    where start_report_month = {{ query_month }}

),

finance_3 as (

    select distinct client_id as member_id, person_id
    from assessments_at_close
    where start_report_month = {{ query_month }}
        and not is_internal_account

),

finance_4 as (

    select distinct person_id as member_id, person_id
    from finance_3

),

finance_5 as (

    select distinct person_id as member_id, person_id
    from assessments_at_close
    where start_report_month = {{ query_month }}
        and not is_internal_account
        and (client_deleted_at is null or client_deleted_at > {{ close_at }})

),

finance_6 as (

    select distinct person_id as member_id, person_id
    from assessments_now
    where start_report_month = {{ query_month }}
        and not is_internal_account
        and (client_deleted_at is null or client_deleted_at > {{ close_at }})

),

finance_7 as (

    select distinct person_id as member_id, person_id
    from assessments_now
    where start_report_month = {{ query_month }}
        and not is_internal_account
        and client_deleted_at is null

),

-- CRM contacts as Marketing's query reads them. Combining the two exports by column name leaves the
-- incremental export's link (named ehr_patient_id) empty, so only full-export rows that are linked and
-- weren't deleted at the time of that export remain.
marketing_query_contacts as (

    select
        k.contact_id,
        k.ehr_client_id as client_id,
        ac.person_id
    from {{ ref('stg_crm__contact_versions') }} as k
    left join accounts as ac
        on ac.client_id = k.ehr_client_id
    where k.export_name = 'full'
        and k.ehr_client_id is not null
        and k.deleted_at is null
        and not k.has_internal_email

),

-- Each contact's latest version across both exports, ranked as int_crm_contacts__current ranks them,
-- but from every version whatever as_of is.
ranked_contacts as (

    select
        contact_id,
        ehr_client_id,
        deleted_at,
        has_internal_email,
        row_number() over (
            partition by contact_id
            order by updated_at desc, export_name = 'incremental' desc
        ) as recency_rank
    from {{ ref('stg_crm__contact_versions') }}

),

current_contacts as (

    select
        k.contact_id,
        k.ehr_client_id as client_id,
        ac.person_id,
        ac.is_internal_account
    from ranked_contacts as k
    left join accounts as ac
        on ac.client_id = k.ehr_client_id
    where k.recency_rank = 1
        and k.ehr_client_id is not null
        and k.deleted_at is null
        and not k.has_internal_email

),

-- Each account's first completed one-to-one visit, of any type: as Marketing's query finds it (latest
-- row, deleted appointments included), from the furthest stage, and without deleted appointments.
first_visits_query as (

    select client_id, min(start_at) as first_visit_at
    from latest_row
    where status = 'Occurred'
        and not is_group
    group by client_id

),

first_visits_current as (

    select client_id, min(start_at) as first_visit_at
    from current_state
    where status = 'Occurred'
        and not is_group
    group by client_id

),

first_visits_completed as (

    select client_id, min(start_at) as first_visit_at
    from current_state
    where status = 'Occurred'
        and not is_group
        and deleted_at is null
    group by client_id

),

-- Each person's first completed one-to-one visit on any of their accounts that aren't internal, and on
-- those that aren't deleted either.
person_first_visits as (

    select
        ac.person_id,
        min(a.start_at) as first_visit_at,
        min(a.start_at) filter (where ac.deleted_at is null) as first_visit_on_live_accounts_at
    from current_state as a
    join accounts as ac
        on ac.client_id = a.client_id
    where a.status = 'Occurred'
        and not a.is_group
        and a.deleted_at is null
        and not ac.is_internal_account
    group by ac.person_id

),

-- People with a live CRM contact linked to any of their accounts.
people_with_contacts as (

    select distinct person_id
    from current_contacts
    where person_id is not null

),

-- Marketing's bridge. Contacts until step 5, people from then on.
marketing_0 as (

    select distinct k.contact_id as member_id, k.person_id
    from marketing_query_contacts as k
    join first_visits_query as f
        on f.client_id = k.client_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}

),

marketing_1 as (

    select distinct k.contact_id as member_id, k.person_id
    from current_contacts as k
    join first_visits_query as f
        on f.client_id = k.client_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}

),

marketing_2 as (

    select distinct k.contact_id as member_id, k.person_id
    from current_contacts as k
    join first_visits_current as f
        on f.client_id = k.client_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}

),

marketing_3 as (

    select distinct k.contact_id as member_id, k.person_id
    from current_contacts as k
    join first_visits_completed as f
        on f.client_id = k.client_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}

),

marketing_4 as (

    select distinct k.contact_id as member_id, k.person_id
    from current_contacts as k
    join first_visits_completed as f
        on f.client_id = k.client_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}
        and not k.is_internal_account

),

marketing_5 as (

    select distinct person_id as member_id, person_id
    from marketing_4

),

marketing_6 as (

    select f.person_id as member_id, f.person_id
    from person_first_visits as f
    join people_with_contacts as k
        on k.person_id = f.person_id
    where {{ to_report_month('f.first_visit_at') }} = {{ query_month }}

),

marketing_7 as (

    select f.person_id as member_id, f.person_id
    from person_first_visits as f
    join people_with_contacts as k
        on k.person_id = f.person_id
    where {{ to_report_month('f.first_visit_on_live_accounts_at') }} = {{ query_month }}

),

marketing_8 as (

    select person_id as member_id, person_id
    from person_first_visits
    where {{ to_report_month('first_visit_on_live_accounts_at') }} = {{ query_month }}

),

marketing_9 as (

    select member_id, person_id from finance_7

),

populations as (

    select 'Finance' as bridge, 0 as step_order, member_id, person_id from finance_0
    union all select 'Finance', 1, member_id, person_id from finance_1
    union all select 'Finance', 2, member_id, person_id from finance_2
    union all select 'Finance', 3, member_id, person_id from finance_3
    union all select 'Finance', 4, member_id, person_id from finance_4
    union all select 'Finance', 5, member_id, person_id from finance_5
    union all select 'Finance', 6, member_id, person_id from finance_6
    union all select 'Finance', 7, member_id, person_id from finance_7
    union all select 'Marketing', 0, member_id, person_id from marketing_0
    union all select 'Marketing', 1, member_id, person_id from marketing_1
    union all select 'Marketing', 2, member_id, person_id from marketing_2
    union all select 'Marketing', 3, member_id, person_id from marketing_3
    union all select 'Marketing', 4, member_id, person_id from marketing_4
    union all select 'Marketing', 5, member_id, person_id from marketing_5
    union all select 'Marketing', 6, member_id, person_id from marketing_6
    union all select 'Marketing', 7, member_id, person_id from marketing_7
    union all select 'Marketing', 8, member_id, person_id from marketing_8
    union all select 'Marketing', 9, member_id, person_id from marketing_9

)

-- The step name comes from rpt_reconciliation_steps; a member at a step it doesn't define has none, and
-- a test catches that.
select
    p.bridge,
    p.step_order,
    s.step,
    p.member_id,
    p.person_id
from populations as p
left join steps as s
    on s.bridge = p.bridge
    and s.step_order = p.step_order
