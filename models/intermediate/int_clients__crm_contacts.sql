-- One row per current CRM contact that links to an EHR client: the link from the CRM side, with the
-- person behind the client and flags for the known link problems. Deleted contacts and links to
-- missing clients stay in, flagged.

with contacts as (

    select * from {{ ref('int_crm_contacts__current') }}
    where is_linked

),

clients as (

    select * from {{ ref('stg_ehr__clients') }}

),

persons as (

    select * from {{ ref('int_clients__persons') }}

)

select
    ct.contact_id,
    ct.ehr_client_id as client_id,
    p.person_id,
    ct.is_deleted as is_contact_deleted,
    cl.client_id is not null as is_client_found,
    -- Deleted by as_of: a deletion that happened later isn't known yet.
    coalesce(cl.deleted_at <= {{ as_of() }}, false) as is_client_deleted,
    -- The contact's name differs from the client's: probably linked to the wrong person.
    coalesce(
        lower(ct.first_name) <> lower(cl.first_name) or lower(ct.last_name) <> lower(cl.last_name),
        false
    ) as is_name_mismatch,
    count(*) over (partition by ct.ehr_client_id) as linked_contact_count
from contacts as ct
left join clients as cl
    on cl.client_id = ct.ehr_client_id
left join persons as p
    on p.client_id = ct.ehr_client_id
