-- rpt_definition_options must agree with the monthly mart: every choice has exactly one recommended
-- option, the recommended option gives the mart's 1AC for the report month, and the 1AB option gives the
-- mart's 1AB. Returns one row per problem.

with options as (

    select * from {{ ref('rpt_definition_options') }}

),

mart as (

    select * from {{ ref('first_appointments_monthly') }}
    where month = date '{{ var("report_month") }}'

),

choices as (

    select
        decision,
        count(*) filter (where is_recommended) as recommended_options,
        max(first_appointments) filter (where is_recommended) as recommended_value
    from options
    group by decision

)

-- With as_of set before any record of the month, the mart rightly ends earlier: the month must be there
-- when as_of is unset, or when it falls inside the months the mart covers.
select 'report month missing from first_appointments_monthly' as problem, null as decision
where not exists (select 1 from mart)
    and (
        {{ as_of_or_null() }} is null
        or date '{{ var("report_month") }}' between
            (select min(month) from {{ ref('first_appointments_monthly') }})
            and (select max(month) from {{ ref('first_appointments_monthly') }})
    )

union all

select 'not exactly one recommended option', decision
from choices
where recommended_options <> 1

union all

select 'recommended option differs from the mart''s 1AC', c.decision
from choices as c
cross join mart as m
where c.recommended_value <> m.first_appointments_completed

union all

select 'the 1AB option differs from the mart''s 1AB', o.decision
from options as o
cross join mart as m
where o.metric = '1AB'
    and o.first_appointments <> m.first_appointments_booked
