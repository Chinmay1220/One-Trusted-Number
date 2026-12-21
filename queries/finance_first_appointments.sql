-- Finance: "first appointments" for September 2026.
-- Completed initial assessments, one per client. Run on 2026-10-03 for month-end close.
-- duckdb < queries/finance_first_appointments.sql   (from the candidate/ directory)
with appts as (
    select *
    from read_csv('data/ehr_appointments.csv', all_varchar = true)
    where _loaded_at <= '2026-10-03T12:00:00Z'
    qualify row_number() over (partition by id order by _loaded_at desc) = 1
)
select count(distinct a.client_id) as first_appointments
from appts a
join read_csv('data/ehr_appointment_types.csv', all_varchar = true) t on t.id = a.appointment_type_id
where t.cpt_category = 'initial_assessment'
  and a.status = 'Occurred'
  and a.deleted_at is null
  and date_trunc('month', timezone('UTC', strptime(a.start, '%Y-%m-%d %H:%M:%S %z'))) = date '2026-09-01';
