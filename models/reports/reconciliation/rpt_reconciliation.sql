-- The two reconciliation bridges: from Finance's 369 and from Marketing's 234 to the trusted number in
-- docs/definition.md, one step per difference. Fixes to bugs in each query come first, then definition
-- choices, then (for Finance) what changed after its close. Each row gives the count after the step,
-- the change, and how many members the step added and removed (rpt_reconciliation_changes lists them).

with steps as (

    select * from {{ ref('rpt_reconciliation_steps') }}

),

counts as (

    select bridge, step_order, count(distinct member_id) as members
    from {{ ref('rpt_reconciliation_populations') }}
    group by bridge, step_order

),

changes as (

    select
        bridge,
        step_order,
        cast(sum(change) filter (where change > 0) as bigint) as added,
        cast(-sum(change) filter (where change < 0) as bigint) as removed
    from {{ ref('rpt_reconciliation_changes') }}
    group by bridge, step_order

),

-- Every defined step, with 0 if it counts nobody.
counted as (

    select
        s.bridge,
        s.step_order,
        s.step,
        s.category,
        s.unit,
        s.explanation,
        coalesce(n.members, 0) as count_after
    from steps as s
    left join counts as n
        on n.bridge = s.bridge
        and n.step_order = s.step_order

)

select
    s.bridge,
    s.step_order,
    s.step,
    s.category,
    s.unit,
    s.count_after,
    s.count_after - lag(s.count_after) over (partition by s.bridge order by s.step_order) as change,
    case when s.step_order > 0 then coalesce(c.added, 0) end as added,
    case when s.step_order > 0 then coalesce(c.removed, 0) end as removed,
    s.explanation
from counted as s
left join changes as c
    on c.bridge = s.bridge
    and c.step_order = s.step_order
order by s.bridge, s.step_order
