-- The people each reconciliation step adds or removes, so every step can be checked record by record.
-- One row per bridge, step and person whose count changes at that step. Members are compared per
-- person, so a step that changes the unit (contacts or accounts to people) shows the duplicates it
-- merges: a person counted twice before and once after. Ids only.

with steps as (

    select bridge, step_order, step
    from {{ ref('rpt_reconciliation_steps') }}

),

populations as (

    select * from {{ ref('rpt_reconciliation_populations') }}

),

-- How many members each person contributes at each step, and which.
per_person as (

    select
        bridge,
        step_order,
        person_id,
        count(distinct member_id) as members,
        string_agg(distinct member_id, ', ' order by member_id) as member_ids
    from populations
    group by bridge, step_order, person_id

),

-- For each step after the first: everyone counted just before it or just after it. The steps come from
-- rpt_reconciliation_steps, so a step that counts nobody still shows everyone it removed.
people_around_steps as (

    select distinct s.bridge, s.step_order, s.step, p.person_id
    from steps as s
    join per_person as p
        on p.bridge = s.bridge
        and p.step_order in (s.step_order, s.step_order - 1)
    where s.step_order > 0

),

compared as (

    select
        x.bridge,
        x.step_order,
        x.step,
        x.person_id,
        coalesce(before.members, 0) as members_before,
        coalesce(after.members, 0) as members_after,
        before.member_ids as member_ids_before,
        after.member_ids as member_ids_after
    from people_around_steps as x
    left join per_person as before
        on before.bridge = x.bridge
        and before.step_order = x.step_order - 1
        and before.person_id = x.person_id
    left join per_person as after
        on after.bridge = x.bridge
        and after.step_order = x.step_order
        and after.person_id = x.person_id

)

select
    bridge,
    step_order,
    step,
    person_id,
    member_ids_before,
    member_ids_after,
    members_before,
    members_after,
    members_after - members_before as change
from compared
where members_after <> members_before
