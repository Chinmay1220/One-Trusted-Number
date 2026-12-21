-- rpt_monthly_comparison must agree with the models it summarises, so its history can be trusted for
-- every month, not only September:
--   * September, the month of the two queries, closes at Finance's close, and there its Finance and
--     Marketing logic give exactly what the original queries count (369 and 234), its trusted number
--     at the close is where Finance's bridge stands before the timing steps (376) and its latest number
--     is where both bridges end (394).
--   * Its months are first_appointments_monthly's: all of them with as_of unset, and every month the
--     mart has when as_of is set (the mart then only sees appointments loaded by as_of).
--   * With as_of unset, every month's latest trusted number is the mart's 1AC.
--   * With as_of set to a month's close or next close, that month's number then is the mart's 1AC, so
--     building at any close checks those months. (A close after the extract has no number to check.)
-- Returns one row per problem.

with comparison as (

    select * from {{ ref('rpt_monthly_comparison') }}

),

mart as (

    select * from {{ ref('first_appointments_monthly') }}

),

queries_month as (

    select * from comparison
    where month = date '{{ var("queries_month") }}'

),

finance_bridge_before_timing as (

    select count_after
    from {{ ref('rpt_reconciliation') }}
    where bridge = 'Finance' and category <> 'timing'
    qualify row_number() over (order by step_order desc) = 1

),

bridge_ends as (

    select bridge, count_after
    from {{ ref('rpt_reconciliation') }}
    qualify row_number() over (partition by bridge order by step_order desc) = 1

)

select 'month of the queries missing' as problem, null as month
where not exists (select 1 from queries_month)

union all

select 'month of the queries doesn''t close at Finance''s close', q.month
from queries_month as q
where q.close_at <> cast('{{ var("finance_close_at") }}' as timestamptz)

union all

select 'Finance''s logic doesn''t give what the original query counts', q.month
from queries_month as q
where q.finance_query_logic is distinct from (select count(*) from {{ ref('baseline_finance_clients') }})

union all

select 'Marketing''s logic doesn''t give what the original query counts', q.month
from queries_month as q
where q.marketing_query_logic is distinct from (select count(*) from {{ ref('baseline_marketing_contacts') }})

union all

select 'trusted number at the close isn''t where Finance''s bridge stands before the timing steps', q.month
from queries_month as q
where q.trusted_at_close is distinct from (select count_after from finance_bridge_before_timing)

union all

select 'latest trusted number isn''t where the bridges end', q.month
from queries_month as q
cross join bridge_ends as e
where q.trusted_latest is distinct from e.count_after

union all

select 'month in the mart but not in the comparison', m.month
from mart as m
left join comparison as c
    on c.month = m.month
where c.month is null

union all

select 'month in the comparison but not in the mart', c.month
from comparison as c
left join mart as m
    on m.month = c.month
where m.month is null
    and {{ as_of_or_null() }} is null

union all

select 'latest trusted number isn''t the mart''s 1AC', c.month
from comparison as c
join mart as m
    on m.month = c.month
where {{ as_of_or_null() }} is null
    and c.trusted_latest <> m.first_appointments_completed

union all

select 'trusted number at the close isn''t the mart''s 1AC built at that close', c.month
from comparison as c
join mart as m
    on m.month = c.month
where c.close_at = {{ as_of_or_null() }}
    and c.trusted_at_close is not null
    and c.trusted_at_close <> m.first_appointments_completed

union all

select 'trusted number at the next close isn''t the mart''s 1AC built at that close', c.month
from comparison as c
join mart as m
    on m.month = c.month
where c.next_close_at = {{ as_of_or_null() }}
    and c.trusted_at_next_close is not null
    and c.trusted_at_next_close <> m.first_appointments_completed
