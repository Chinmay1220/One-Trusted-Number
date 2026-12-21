-- One row per EHR client account: the person it belongs to, its status and flags, its CRM contacts,
-- and whether it is left out of the metrics, as of the as_of variable. Names, birth dates, emails and
-- phones stay in staging: the marts carry ids only.

with clients as (

    select * from {{ ref('stg_ehr__clients') }}

),

persons as (

    select * from {{ ref('int_clients__persons') }}

),

-- Current CRM contacts that link to each account, deleted contacts aside.
crm_contacts as (

    select
        l.client_id,
        count(*) as crm_contact_count,
        min(c.created_at) as first_crm_contact_created_at
    from {{ ref('int_clients__crm_contacts') }} as l
    join {{ ref('int_crm_contacts__current') }} as c
        on c.contact_id = l.contact_id
    where not l.is_contact_deleted
    group by l.client_id

),

-- Archive and deletion as of as_of: one that happened later isn't known yet. (By default, with no
-- cut-off, every archive and deletion in the file counts.)
as_of_status as (

    select
        client_id,
        case when archived_at <= {{ as_of() }} then archived_at end as archived_at,
        case when deleted_at <= {{ as_of() }} then deleted_at end as deleted_at
    from clients

),

joined as (

    select
        c.client_id,
        p.person_id,
        p.person_account_count,
        p.is_primary_account,
        p.has_pending_match,
        c.timezone,
        c.created_at,
        s.archived_at,
        s.deleted_at,
        case
            when s.deleted_at is not null then 'deleted'
            when s.archived_at is not null then 'archived'
            else 'active'
        end as account_status,
        c.is_internal_account,
        c.is_test_account,
        s.deleted_at is not null as is_deleted,
        s.archived_at is not null as is_archived,
        coalesce(s.archived_at = {{ extract_at() }}, false) as is_archived_at_extract,
        c.is_created_after_extract,
        c.is_timezone_missing,
        c.is_timezone_outside_north_america,
        coalesce(k.crm_contact_count, 0) as crm_contact_count,
        k.first_crm_contact_created_at
    from clients as c
    join as_of_status as s
        on s.client_id = c.client_id
    join persons as p
        on p.client_id = c.client_id
    left join crm_contacts as k
        on k.client_id = c.client_id

)

select
    *,
    -- Any of the person's accounts has a live CRM contact.
    max(crm_contact_count > 0) over (partition by person_id) as person_has_crm_contact,
    -- Accounts left out of every metric, and why (first reason that applies). Test accounts are a
    -- subset of internal ones.
    case
        when is_test_account then 'test account'
        when is_internal_account then 'internal account'
        when is_deleted then 'deleted account'
    end as exclusion_reason,
    is_internal_account or is_deleted as is_excluded_from_metrics
from joined
