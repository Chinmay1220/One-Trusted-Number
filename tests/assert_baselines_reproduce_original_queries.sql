-- The two original queries, rebuilt in dbt, must reproduce what the original files return on these
-- extracts when run with the DuckDB command-line tool: Finance 369, Marketing 234. If this fails, the
-- reconciliation no longer starts from the teams' numbers. Returns one row per team that doesn't match.

with reproduced as (
    select
        'finance' as team,
        369 as original_result,
        (select count(distinct client_id) from {{ ref('baseline_finance_clients') }}) as dbt_result
    union all
    select
        'marketing',
        234,
        (select count(distinct contact_id) from {{ ref('baseline_marketing_contacts') }})
)
select *
from reproduced
where dbt_result <> original_result
