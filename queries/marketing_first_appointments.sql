-- Marketing: "first appointments" for September 2026.
-- CRM contacts whose first-ever visit (any 1:1 appointment) happened in September.
-- duckdb < queries/marketing_first_appointments.sql   (from the candidate/ directory)
with contacts as (
    select id as contact_id, ehr_client_id
    from read_csv(
        ['data/crm_contacts_full_2026-09-14.csv',
         'data/crm_contacts_incremental_2026-09-15_2026-10-31.csv'],
        union_by_name = true, all_varchar = true)
    where ehr_client_id is not null
      and deleted_at is null
      and emails not like '%clinic.internal%'
),
appts as (
    select *
    from read_csv('data/ehr_appointments.csv', all_varchar = true)
    qualify row_number() over (partition by id order by _loaded_at desc) = 1
),
first_visit as (
    select client_id, min(strptime(start, '%Y-%m-%d %H:%M:%S %z')) as first_visited_at
    from appts
    where status = 'Occurred' and is_group = 'false'
    group by client_id
)
select count(distinct c.contact_id) as first_appointments
from contacts c
join first_visit f on f.client_id = c.ehr_client_id
where date_trunc('month', timezone('America/New_York', f.first_visited_at)) = date '2026-09-01';
