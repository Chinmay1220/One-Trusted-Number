-- The reconciliation must hold together. Each bridge starts from exactly the accounts or contacts its
-- original query counts, its steps run without gaps, every step counts someone, and what it counts
-- matches its unit; each step's count is the previous one plus the members rpt_reconciliation_changes
-- says it added, minus those it removed; both bridges end at the same number, and that number is the
-- trusted 1AC in first_appointments_monthly: with as_of unset, at the end of the bridges; with as_of
-- at Finance's close, at the last step before the timing steps. Returns one row per problem.

with bridge as (

    select * from {{ ref('rpt_reconciliation') }}

),

populations as (

    select * from {{ ref('rpt_reconciliation_populations') }}

),

mart as (

    select * from {{ ref('first_appointments_monthly') }}
    where month = date '{{ var("queries_month") }}'

),

finance_start as (

    select member_id from populations
    where bridge = 'Finance' and step_order = 0

),

marketing_start as (

    select member_id from populations
    where bridge = 'Marketing' and step_order = 0

),

finance_query as (

    select client_id as member_id from {{ ref('baseline_finance_clients') }}

),

marketing_query as (

    select contact_id as member_id from {{ ref('baseline_marketing_contacts') }}

),

ends as (

    select bridge, count_after
    from bridge
    qualify row_number() over (partition by bridge order by step_order desc) = 1

),

finance_at_close as (

    select count_after
    from bridge
    where bridge = 'Finance' and category <> 'timing'
    qualify row_number() over (order by step_order desc) = 1

)

select 'Finance start isn''t the original query''s accounts' as problem, member_id as detail
from (
    (select member_id from finance_start except select member_id from finance_query)
    union all
    (select member_id from finance_query except select member_id from finance_start)
)

union all

select 'Marketing start isn''t the original query''s contacts', member_id
from (
    (select member_id from marketing_start except select member_id from marketing_query)
    union all
    (select member_id from marketing_query except select member_id from marketing_start)
)

union all

select 'steps don''t run 0, 1, 2, ... without gaps', bridge
from bridge
group by bridge
having min(step_order) <> 0 or max(step_order) <> count(*) - 1

union all

select 'a step counts nobody', bridge || ' step ' || step_order
from bridge
where count_after = 0

union all

-- People steps count person ids, account steps EHR client ids, contact steps CRM contact ids.
select 'members don''t match the step''s unit', p.bridge || ' step ' || p.step_order
from populations as p
join bridge as b
    on b.bridge = p.bridge
    and b.step_order = p.step_order
where (b.unit = 'people' and p.member_id <> p.person_id)
    or (b.unit = 'accounts' and p.member_id not in (select client_id from {{ ref('stg_ehr__clients') }}))
    or (b.unit = 'contacts' and p.member_id not in (select contact_id from {{ ref('stg_crm__contact_versions') }}))
group by p.bridge, p.step_order

union all

select 'count doesn''t follow from the members added and removed', bridge || ' step ' || step_order
from (
    select
        *,
        lag(count_after) over (partition by bridge order by step_order) as previous_count
    from bridge
)
where step_order > 0
    and count_after <> previous_count + added - removed

union all

select 'the bridges end at different numbers', null
from ends
having min(count_after) <> max(count_after)

union all

-- With as_of set before any record of the month, the mart rightly ends earlier.
select 'report month missing from first_appointments_monthly', null
where not exists (select 1 from mart)
    and (
        {{ as_of_or_null() }} is null
        or date '{{ var("queries_month") }}' between
            (select min(month) from {{ ref('first_appointments_monthly') }})
            and (select max(month) from {{ ref('first_appointments_monthly') }})
    )

union all

select 'bridge doesn''t end at the mart''s 1AC', e.bridge
from ends as e
cross join mart as m
where {{ as_of_or_null() }} is null
    and e.count_after <> m.first_appointments_completed

union all

select 'Finance''s bridge at its close doesn''t match the mart''s 1AC', null
from finance_at_close as f
cross join mart as m
where {{ as_of_or_null() }} = cast('{{ var("finance_close_at") }}' as timestamptz)
    and f.count_after <> m.first_appointments_completed
