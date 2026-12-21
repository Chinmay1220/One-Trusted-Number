-- Every month under the old and the new logic: what Finance's and Marketing's original queries give
-- for each month, next to the trusted number (1AC, docs/definition.md) at the month's close, at the
-- next month's close (when the definition makes it final) and with every row. It shows whether
-- September's gap is typical, how much a month moves after its close, and sharp month-to-month drops.
--
-- Each month's close is taken to run on the 3rd of the following month at 12:00 UTC, as Finance's
-- September close did. Like the reconciliation, it reads only inputs that don't depend on the as_of
-- variable, so it is the same whatever as_of a build uses. A test checks it against
-- first_appointments_monthly and the reconciliation bridges.

with history as (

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

assessment_versions as (

    select v.*
    from history as v
    join assessment_types as t
        on t.appointment_type_id = v.appointment_type_id

),

-- Every month from the first initial assessment's start or booking to the last, as first_appointments_monthly
-- spans them, with the month's close and the next month's.
months as (

    select
        month,
        timezone('UTC', cast(month + interval 1 month + interval 2 day + interval 12 hour as timestamp))
            as close_at,
        timezone('UTC', cast(month + interval 2 month + interval 2 day + interval 12 hour as timestamp))
            as next_close_at
    from (
        select cast(unnest(generate_series(
            least(min(start_report_month), min(booked_report_month)),
            greatest(max(start_report_month), max(booked_report_month)),
            interval 1 month
        )) as date) as month
        from assessment_versions
    )

),

-- Finance's query, run at each month's close: each appointment's latest row loaded by then, with the
-- month taken in UTC, counting accounts.
finance_rows as (

    select
        m.month,
        v.client_id,
        v.status,
        v.deleted_at
    from assessment_versions as v
    join months as m
        on m.month = cast(date_trunc('month', timezone('UTC', v.start_at)) as date)
    where v.loaded_at <= m.close_at
    qualify row_number() over (partition by v.appointment_id order by v.loaded_at desc) = 1

),

finance_query as (

    select month, count(distinct client_id) as finance_query_logic
    from finance_rows
    where status = 'Occurred'
        and deleted_at is null
    group by month

),

-- Marketing's query, run with every row: CRM contacts linked in the full export, by the month of their
-- account's first completed one-to-one visit in New York time, from each appointment's latest row.
marketing_contacts as (

    select contact_id, ehr_client_id
    from {{ ref('stg_crm__contact_versions') }}
    where export_name = 'full'
        and ehr_client_id is not null
        and deleted_at is null
        -- The query's own filter: no email containing clinic.internal anywhere.
        and len(list_filter(emails, lambda e: e like '%clinic.internal%')) = 0

),

latest_rows as (

    select * from history
    qualify row_number() over (partition by appointment_id order by loaded_at desc) = 1

),

marketing_first_visits as (

    select client_id, min(start_at) as first_visit_at
    from latest_rows
    where status = 'Occurred'
        and not is_group
    group by client_id

),

marketing_query as (

    select
        {{ to_report_month('f.first_visit_at') }} as month,
        count(distinct k.contact_id) as marketing_query_logic
    from marketing_contacts as k
    join marketing_first_visits as f
        on f.client_id = k.ehr_client_id
    group by 1

),

-- The trusted number at a moment: people with a completed initial assessment that started in the month,
-- from the version current at that moment, on accounts that aren't internal or deleted by then.
trusted_at_close as (

    select m.month, count(distinct a.person_id) as trusted_at_close
    from assessment_versions as v
    join months as m
        on m.month = v.start_report_month
    join accounts as a
        on a.client_id = v.client_id
    where not v.is_late_arrival
        and v.valid_from <= m.close_at
        and (v.valid_to is null or v.valid_to > m.close_at)
        and v.status = 'Occurred'
        and v.deleted_at is null
        and not a.is_internal_account
        and (a.deleted_at is null or a.deleted_at > m.close_at)
    group by m.month

),

trusted_at_next_close as (

    select m.month, count(distinct a.person_id) as trusted_at_next_close
    from assessment_versions as v
    join months as m
        on m.month = v.start_report_month
    join accounts as a
        on a.client_id = v.client_id
    where not v.is_late_arrival
        and v.valid_from <= m.next_close_at
        and (v.valid_to is null or v.valid_to > m.next_close_at)
        and v.status = 'Occurred'
        and v.deleted_at is null
        and not a.is_internal_account
        and (a.deleted_at is null or a.deleted_at > m.next_close_at)
    group by m.month

),

trusted_latest as (

    select v.start_report_month as month, count(distinct a.person_id) as trusted_latest
    from assessment_versions as v
    join accounts as a
        on a.client_id = v.client_id
    where not v.is_late_arrival
        and v.valid_to is null
        and v.status = 'Occurred'
        and v.deleted_at is null
        and not a.is_internal_account
        and a.deleted_at is null
    group by v.start_report_month

),

-- A number at a close is only known when the close came before the extract: nothing in the files
-- happened after it (rows loaded later are new bookings and late copies of earlier events), so the
-- state at a later close can't be rebuilt.
combined as (

    select
        m.month,
        timezone('{{ var("report_tz") }}', cast(m.month + interval 1 month as timestamp))
            <= {{ extract_at() }} as is_month_complete,
        m.next_close_at <= {{ extract_at() }} as is_final,
        m.close_at,
        m.next_close_at,
        case when m.close_at <= {{ extract_at() }} then coalesce(f.finance_query_logic, 0) end
            as finance_query_logic,
        coalesce(k.marketing_query_logic, 0) as marketing_query_logic,
        case when m.close_at <= {{ extract_at() }} then coalesce(c.trusted_at_close, 0) end
            as trusted_at_close,
        case when m.next_close_at <= {{ extract_at() }} then coalesce(n.trusted_at_next_close, 0) end
            as trusted_at_next_close,
        coalesce(l.trusted_latest, 0) as trusted_latest
    from months as m
    left join finance_query as f
        on f.month = m.month
    left join marketing_query as k
        on k.month = m.month
    left join trusted_at_close as c
        on c.month = m.month
    left join trusted_at_next_close as n
        on n.month = m.month
    left join trusted_latest as l
        on l.month = m.month

),

compared as (

    select
        *,
        trusted_at_next_close - trusted_at_close as change_after_close,
        trusted_latest - trusted_at_next_close as change_after_next_close,
        trusted_latest - finance_query_logic as difference_from_finance_query,
        trusted_latest - marketing_query_logic as difference_from_marketing_query,
        trusted_latest - lag(trusted_latest) over (order by month) as change_from_previous_month,
        lag(trusted_latest) over (order by month) as previous_month_trusted_latest
    from combined

)

select
    month,
    is_month_complete,
    is_final,
    close_at,
    next_close_at,
    finance_query_logic,
    marketing_query_logic,
    trusted_at_close,
    trusted_at_next_close,
    trusted_latest,
    change_after_close,
    change_after_next_close,
    difference_from_finance_query,
    difference_from_marketing_query,
    change_from_previous_month,
    -- A complete month more than 20% and more than 20 people below the month before: worth a look,
    -- whether it's real (fewer new clients) or a gap in the data.
    coalesce(
        is_month_complete
            and change_from_previous_month < -20
            and change_from_previous_month < -0.2 * previous_month_trusted_latest,
        false
    ) as is_sharp_drop
from compared
order by month
