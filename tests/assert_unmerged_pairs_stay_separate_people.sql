-- Accounts decided to be different people, or still waiting for a decision, must not end up as one
-- person - for example through a third account that matches both.
-- Returns every such pair that shares a person_id.

select
    o.client_id_a,
    o.client_id_b,
    o.decision,
    a.person_id
from {{ ref('person_match_overrides') }} as o
join {{ ref('int_clients__persons') }} as a
    on a.client_id = o.client_id_a
join {{ ref('int_clients__persons') }} as b
    on b.client_id = o.client_id_b
where o.decision in ('different_people', 'pending')
    and a.person_id = b.person_id
