-- History of every EHR client account, one version for each change between deliveries.
-- The clients file is a full copy of every account each time it's delivered, so a new delivery
-- overwrites what an account said before. This snapshot keeps every version.
--
-- It records the raw file, as delivered, not a model: cleaning rules can change later, and the history
-- should be of the data itself.
-- * check on every column: updated_at can't be trusted (it only repeats the created, archived or
--   deleted time), so every column is compared.
-- * hard_deletes new_record: an account missing from a later delivery gets a final version with
--   dbt_is_deleted = 'True', so a removal is recorded instead of hidden.
-- * Versions are dated by the delivery's extract moment (macros/snapshots.sql).
-- It holds personal data, so it needs the same access limits as the raw file.

{% snapshot snp_ehr_clients %}

{{
    config(
        unique_key='id',
        strategy='check',
        check_cols='all',
        hard_deletes='new_record',
    )
}}

{{ refuse_changes_under_an_old_extract(source('ehr', 'ehr_clients'), 'id') }}

-- Recorded only after the delivery passes the staging checks: a broken file, such as a renamed column
-- or a known problem past its limit, stops the build before it reaches the history.
-- depends_on: {{ ref('stg_ehr__clients') }}
select * from {{ source('ehr', 'ehr_clients') }}

{% endsnapshot %}
