-- A check on first_appointments_monthly: report_month's 1AC, new-client 1AC and 1AB, recomputed from the
-- raw files with plain SQL and none of the models or macros. With as_of set, it uses only what was
-- known then; otherwise every row in the files. The logic is written independently:
--   current state  each appointment's version with the furthest stage (deleted > status > booking),
--                  the latest loaded among those, among versions loaded by as_of
--   people         accounts with the same name and birth date, when any two of them share a phone or
--                  an email; test accounts are never grouped
--   exclusions     internal accounts, and accounts deleted by as_of
--   months         start and booking dates in New York time
-- Run it with:  dbt compile --select check_first_appointments_from_scratch
--               (add the same --vars as the build being checked, e.g. as_of)
--               then run target/compiled/one_trusted_number/analyses/check_first_appointments_from_scratch.sql
--               with the DuckDB command-line tool, from the repo folder, against one_trusted_number.duckdb.

{%- set cut_off = var('as_of') or 'infinity' %}

with versions as (

    select distinct * from {{ source('ehr', 'ehr_appointments') }}
    where cast(_loaded_at as timestamptz) <= timestamptz '{{ cut_off }}'

),

appointments as (

    select
        id as appointment_id,
        client_id,
        appointment_type_id,
        nullif(trim(status), '') as status,
        nullif(trim(deleted_at), '') is not null as is_deleted,
        strptime(start, '%Y-%m-%d %H:%M:%S %z') as start_at,
        date_trunc('month', timezone('America/New_York', strptime(start, '%Y-%m-%d %H:%M:%S %z'))) as start_month,
        date_trunc('month', timezone('America/New_York', strptime(created_at, '%Y-%m-%d %H:%M:%S %z'))) as booked_month
    from versions
    qualify row_number() over (
        partition by id
        order by
            case
                when nullif(trim(deleted_at), '') is not null then 3
                when nullif(trim(status), '') is not null then 2
                else 1
            end desc,
            _loaded_at desc
    ) = 1

),

clients as (

    select
        id as client_id,
        lower(trim(first_name)) as first_name,
        lower(trim(last_name)) as last_name,
        dob,
        lower(trim(email)) as email,
        -- Digits only, extension removed, leading country code 1 dropped.
        case
            when length(digits) = 11 and starts_with(digits, '1') then substr(digits, 2)
            when length(digits) = 10 then digits
        end as phone10,
        lower(trim(email)) like '%@clinic.internal' as is_internal,
        lower(trim(email)) like 'ops-testing+%@clinic.internal' as is_test,
        coalesce(
            strptime(nullif(trim(deleted_at), ''), '%Y-%m-%d %H:%M:%S %z') <= timestamptz '{{ cut_off }}',
            false
        ) as is_deleted
    from (
        select
            *,
            regexp_replace(regexp_replace(phone_number, '(?i)\s*ext.*$', ''), '[^0-9]', '', 'g') as digits
        from {{ source('ehr', 'ehr_clients') }}
    )

),

-- Name-and-birth-date groups where at least two accounts share a phone or an email.
confirmed_groups as (

    select a.first_name, a.last_name, a.dob, min(least(a.client_id, b.client_id)) as person_id
    from clients as a
    join clients as b
        on a.first_name = b.first_name
        and a.last_name = b.last_name
        and a.dob = b.dob
        and a.client_id <> b.client_id
    where not a.is_test
        and not b.is_test
        and (a.phone10 = b.phone10 or a.email = b.email)
    group by a.first_name, a.last_name, a.dob

),

people as (

    select
        c.client_id,
        c.is_internal or c.is_deleted as is_excluded,
        case when c.is_test then c.client_id else coalesce(g.person_id, c.client_id) end as person_id
    from clients as c
    left join confirmed_groups as g
        on g.first_name = c.first_name
        and g.last_name = c.last_name
        and g.dob = c.dob

),

visits as (

    select a.*, p.person_id, p.is_excluded
    from appointments as a
    join people as p
        on p.client_id = a.client_id

),

first_visit as (

    select person_id, min(start_at) as first_completed_visit_at
    from visits
    where status = 'Occurred' and not is_deleted
    group by person_id

)

select
    date '{{ var("report_month") }}' as report_month,
    count(distinct v.person_id) filter (
        where v.status = 'Occurred' and not v.is_deleted and not v.is_excluded
            and v.start_month = date '{{ var("report_month") }}'
    ) as first_appointments_completed,
    count(distinct v.person_id) filter (
        where v.status = 'Occurred' and not v.is_deleted and not v.is_excluded
            and v.start_month = date '{{ var("report_month") }}'
            and v.appointment_type_id = '101'
            and not coalesce(f.first_completed_visit_at < v.start_at, false)
    ) as new_client_first_appointments,
    count(distinct v.person_id) filter (
        where not v.is_deleted and not v.is_excluded
            and v.booked_month = date '{{ var("report_month") }}'
    ) as first_appointments_booked
from visits as v
left join first_visit as f
    on f.person_id = v.person_id
where v.appointment_type_id in ('101', '102')
