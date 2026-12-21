-- One row per EHR client account, with the person it belongs to. Some people hold two or three
-- accounts; counting accounts would count them more than once.
--
-- Two accounts are matched automatically when they have the same first name, last name and date of
-- birth, and also share a phone number or an email address. Names and a birth date alone aren't
-- enough: pairs that match only on those wait for a decision in the person_match_overrides seed
-- (decision 'pending'), and aren't merged until someone decides. The seed can also merge a pair the
-- rule misses ('same_person') or keep apart a pair it matches ('different_people').
--
-- Test accounts aren't people, so they're never matched (they share one name, birth date and phone).
--
-- Matched accounts form groups (a person with three accounts may be matched through any two pairs).
-- Each group's person_id is its lowest client id, which is its earliest account.

with recursive

clients as (

    select * from {{ ref('stg_ehr__clients') }}

),

overrides as (

    -- Each pair in a fixed order, however it was entered.
    select
        least(client_id_a, client_id_b) as client_id_a,
        greatest(client_id_a, client_id_b) as client_id_b,
        decision
    from {{ ref('person_match_overrides') }}

),

automatic_matches as (

    select
        a.client_id as client_id_a,
        b.client_id as client_id_b
    from clients as a
    join clients as b
        on lower(a.first_name) = lower(b.first_name)
        and lower(a.last_name) = lower(b.last_name)
        and a.date_of_birth = b.date_of_birth
        and a.client_id < b.client_id
    where (a.phone = b.phone or a.email = b.email)
        and not a.is_test_account
        and not b.is_test_account

),

matches as (

    select m.client_id_a, m.client_id_b
    from automatic_matches as m
    where not exists (
        select 1 from overrides as o
        where o.decision = 'different_people'
            and o.client_id_a = m.client_id_a
            and o.client_id_b = m.client_id_b
    )

    union

    select client_id_a, client_id_b
    from overrides
    where decision = 'same_person'

),

edges as (

    select client_id_a as from_id, client_id_b as to_id from matches
    union all
    select client_id_b as from_id, client_id_a as to_id from matches

),

-- Every account each account can reach through matches, itself included.
reachable (client_id, reachable_id) as (

    select client_id, client_id from clients

    union

    select reachable.client_id, edges.to_id
    from reachable
    join edges
        on edges.from_id = reachable.reachable_id

),

persons as (

    select
        client_id,
        arg_min(reachable_id, cast(reachable_id as bigint)) as person_id
    from reachable
    group by client_id

)

select
    p.client_id,
    p.person_id,
    count(*) over (partition by p.person_id) as person_account_count,
    p.client_id = p.person_id as is_primary_account,
    exists (
        select 1 from overrides as o
        where o.decision = 'same_person'
            and p.client_id in (o.client_id_a, o.client_id_b)
    ) as is_matched_manually,
    exists (
        select 1 from overrides as o
        where o.decision = 'pending'
            and p.client_id in (o.client_id_a, o.client_id_b)
    ) as has_pending_match
from persons as p
