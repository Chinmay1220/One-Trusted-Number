-- Marketing's query from queries/marketing_first_appointments.sql, rebuilt on the raw sources with its
-- logic unchanged. Only three things differ from the original file:
--   1. The read_csv(...) calls are replaced by source() references. The original reads both CRM
--      exports in one read_csv call with union_by_name = true; here the two sources are combined with
--      UNION ALL BY NAME, which matches columns by name the same way. The incremental export's links
--      therefore still land in a separate ehr_patient_id column that the query ignores, as in the
--      original.
--   2. The final select returns the contacts it counts, one row each, with their EHR client id,
--      instead of count(distinct contact_id). Counting the rows gives Marketing's number.
--   3. The trailing semicolon is removed, as dbt requires.
-- It reads the sources directly, not the staging models, so the original logic stays intact.

with contacts as (
    select id as contact_id, ehr_client_id
    from (
        select * from {{ source('crm', 'crm_contacts_full') }}
        union all by name
        select * from {{ source('crm', 'crm_contacts_incremental') }}
    )
    where ehr_client_id is not null
      and deleted_at is null
      and emails not like '%clinic.internal%'
),
appts as (
    select *
    from {{ source('ehr', 'ehr_appointments') }}
    qualify row_number() over (partition by id order by _loaded_at desc) = 1
),
first_visit as (
    select client_id, min(strptime(start, '%Y-%m-%d %H:%M:%S %z')) as first_visited_at
    from appts
    where status = 'Occurred' and is_group = 'false'
    group by client_id
)
select distinct c.contact_id, c.ehr_client_id
from contacts c
join first_visit f on f.client_id = c.ehr_client_id
where date_trunc('month', timezone('America/New_York', f.first_visited_at)) = date '2026-09-01'
