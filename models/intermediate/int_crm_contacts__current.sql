-- One row per CRM contact: its latest version across the full and incremental exports, as of the as_of
-- variable (by default, every version).
--
-- A contact updated after the full export appears in both exports. The incremental version is always
-- the newer one (checked: no ties, never older), and between the two exports links are only ever added,
-- never removed or changed. Ties on updated_at would go to the incremental export.
--
-- The CRM can only be rewound to its two export snapshots: with as_of set, a contact whose only
-- versions were updated after as_of is left out, and a contact's state between snapshots isn't known.

with versions as (

    select * from {{ ref('stg_crm__contact_versions') }}
    where updated_at <= {{ as_of() }}

),

ranked as (

    select
        *,
        count(*) over (partition by contact_id) as export_count,
        row_number() over (
            partition by contact_id
            order by updated_at desc, export_name = 'incremental' desc
        ) as recency_rank
    from versions

)

select
    contact_id,
    export_name as current_export_name,
    export_count,
    first_name,
    last_name,
    emails,
    primary_email,
    phones,
    primary_phone,
    ehr_client_id,
    external_id,
    created_at,
    updated_at,
    deleted_at,
    is_linked,
    is_deleted,
    has_no_email_or_phone,
    has_internal_email,
    is_created_after_extract
from ranked
where recency_rank = 1
