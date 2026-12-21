-- Finance's query from queries/finance_first_appointments.sql, rebuilt on the raw sources with its
-- logic unchanged. Only three things differ from the original file:
--   1. The read_csv(...) calls are replaced by source() references, which compile to the same calls.
--   2. The final select returns the clients it counts, one row each, instead of
--      count(distinct client_id). Counting the rows gives Finance's number.
--   3. The trailing semicolon is removed, as dbt requires.
-- It reads the sources directly, not the staging models, so the original logic stays intact.

with appts as (
    select *
    from {{ source('ehr', 'ehr_appointments') }}
    where _loaded_at <= '2026-10-03T12:00:00Z'
    qualify row_number() over (partition by id order by _loaded_at desc) = 1
)
select distinct a.client_id
from appts a
join {{ source('ehr', 'ehr_appointment_types') }} t on t.id = a.appointment_type_id
where t.cpt_category = 'initial_assessment'
  and a.status = 'Occurred'
  and a.deleted_at is null
  and date_trunc('month', timezone('UTC', strptime(a.start, '%Y-%m-%d %H:%M:%S %z'))) = date '2026-09-01'
