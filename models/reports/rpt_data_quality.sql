-- One row per known problem in the five files: how many records it affects today, whether it can change
-- a first-appointments number, how the models handle it, what to fix at the source, and the test that
-- watches it. The counts are live, so the list tracks every new extract; issues that depend on time
-- (statuses, deletions, links) are counted as of the as_of variable, like every mart.
--
-- A known-issue test warns while its count stays at or below today's and fails the build if it grows.
-- Every test that can warn instead of failing is named here (checked by
-- assert_data_quality_report_covers_known_issue_tests), so every warning in a build has a row that
-- explains it.

with clients as (

    select * from {{ ref('stg_ehr__clients') }}

),

persons as (

    select * from {{ ref('int_clients__persons') }}

),

accounts as (

    select * from {{ ref('dim_clients') }}

),

match_overrides as (

    select * from {{ ref('person_match_overrides') }}

),

versions as (

    select * from {{ ref('stg_ehr__appointment_versions') }}

),

history as (

    select * from {{ ref('int_appointments__history') }}

),

appointments as (

    select * from {{ ref('fct_appointments') }}

),

assessments as (

    select * from {{ ref('fct_initial_assessments') }}

),

appointment_types as (

    select * from {{ ref('stg_ehr__appointment_types') }}

),

contact_versions as (

    select * from {{ ref('stg_crm__contact_versions') }}

),

contacts as (

    select * from {{ ref('int_crm_contacts__current') }}

),

contact_links as (

    select * from {{ ref('int_clients__crm_contacts') }}

),

monthly_comparison as (

    select * from {{ ref('rpt_monthly_comparison') }}

),

issues as (

    -- EHR clients

    select
        1 as issue_order,
        'ehr_clients' as source_file,
        'One person with several EHR accounts' as issue,
        (select count(*) from (
            select person_id from persons group by person_id having count(*) > 1
        )) as affected,
        'people' as unit,
        true as can_change_the_number,
        'Accounts are matched into people (int_clients__persons) on name and birth date plus a shared '
            || 'phone or email, and every number counts people.' as handling,
        'Check for an existing account at intake, and merge duplicates in the EHR.' as fix_at_source,
        cast(null as varchar) as watched_by_tests

    union all

    select
        2, 'ehr_clients', 'Possible duplicate accounts waiting for a decision',
        (select count(*) from match_overrides where decision = 'pending'),
        'pairs of accounts', true,
        'Kept as separate people until someone decides in seeds/person_match_overrides.csv.',
        'Have someone who can check the records decide each pair.',
        'person_match_overrides_pending_decisions'

    union all

    select
        3, 'ehr_clients', 'Person matched to more than three accounts',
        (select count(*) from (
            select person_id from persons group by person_id having count(*) > 3
        )),
        'people', true,
        'None today. A bigger group probably means a wrong match, such as people sharing a phone, so '
            || 'it would be checked and split with seeds/person_match_overrides.csv.',
        'Check for an existing account at intake.',
        'int_clients__persons_at_most_three_accounts'

    union all

    select
        4, 'ehr_clients', 'Test accounts in the production EHR',
        (select count(*) from clients where is_test_account),
        'accounts', true,
        'Left out of every number (dim_clients.exclusion_reason).',
        'Flag test accounts in the EHR, or test in a separate environment.',
        null

    union all

    select
        5, 'ehr_clients', 'Other internal accounts (clinic.internal emails)',
        (select count(*) from clients where is_internal_account and not is_test_account),
        'accounts', true,
        'Left out of every number.',
        'Flag staff and demo accounts in the EHR.',
        null

    union all

    select
        6, 'ehr_clients', 'Deleted accounts',
        (select count(*) from accounts where is_deleted),
        'accounts', true,
        'Left out of every number, from the moment of deletion.',
        'Confirm with the EHR team what deleting an account means.',
        null

    union all

    select
        7, 'ehr_clients', 'Archive date stamped at the extract moment',
        (select count(*) from clients where is_archived_at_extract),
        'accounts', false,
        'Flagged and never read as a real archive date. Archive dates aren''t used in any number.',
        'Find the job that stamped them, and keep the real archive dates.',
        'stg_ehr__clients_known_issue_archived_at_extract'

    union all

    select
        8, 'ehr_clients', 'Accounts created after the extract',
        (select count(*) from clients where is_created_after_extract),
        'accounts', false,
        'Flagged and kept.',
        'Check the extract cut-off.',
        'stg_ehr__clients_known_issue_created_after_extract'

    union all

    select
        9, 'ehr_clients', 'Timezone outside North America (Asia/Dhaka)',
        (select count(*) from clients where is_timezone_outside_north_america),
        'accounts', false,
        'Flagged. Report dates are taken in New York time, not the client''s timezone.',
        'Limit the timezone field to the clinic''s timezones.',
        'stg_ehr__clients_known_issue_timezone_outside_north_america'

    union all

    select
        10, 'ehr_clients', 'No timezone',
        (select count(*) from clients where is_timezone_missing),
        'accounts', false,
        'None needed: report dates are taken in New York time.',
        'Make the timezone required.',
        null

    union all

    select
        11, 'ehr_clients', 'Phone numbers in many formats',
        (select count(*) from clients where phone_raw is not null and phone_raw is distinct from phone),
        'accounts', false,
        'Converted to +1 and 10 digits in staging, with the extension kept apart, so phones match '
            || 'across accounts and the CRM.',
        'Validate and format phone numbers at intake.',
        null

    union all

    select
        12, 'ehr_clients', 'Email address shared by different people',
        (select count(*) from (
            select c.email
            from clients as c
            join persons as p
                on p.client_id = c.client_id
            where not c.is_test_account
                and c.email is not null
            group by c.email
            having count(distinct p.person_id) > 1
        )),
        'email addresses', false,
        'An email alone never matches two accounts: name and birth date must agree too.',
        'Verify emails at intake.',
        null

    union all

    select
        13, 'ehr_clients', 'Agency referral inbox stored as the client''s email',
        (select count(*) from clients where email like 'referrals@%'),
        'accounts', false,
        'Same as shared emails: never used alone to match accounts.',
        'Add a separate "referred by" field.',
        null

    union all

    select
        14, 'ehr_clients', 'updated_at only repeats the created, archived or deleted time',
        (select count(*) from clients
            where updated_at = created_at or updated_at = archived_at or updated_at = deleted_at),
        'accounts', false,
        'Not used. Loading changed clients by updated_at would miss edits, so in production the file '
            || 'is compared column by column (a dbt snapshot).',
        'Update updated_at on every edit.',
        null

    -- EHR appointments

    union all

    select
        15, 'ehr_appointments', 'Exact duplicate rows',
        (select count(*) from {{ source('ehr', 'ehr_appointments') }}) - (select count(*) from versions),
        'rows', false,
        'Removed in staging.',
        'Stop the loader writing a row twice.',
        null

    union all

    select
        16, 'ehr_appointments', 'Booking row loaded after the appointment''s status',
        (select count(distinct appointment_id) from history
            where is_late_arrival and version_stage = 'booking'),
        'appointments', true,
        'The current state is the furthest stage recorded (booking, then status, then deletion), not '
            || 'the latest row, so a late booking row never hides a status.',
        'Load each appointment''s changes in the order they happened.',
        'int_appointments__history_known_issue_late_arrivals'

    union all

    select
        17, 'ehr_appointments', 'Status row loaded after the appointment''s deletion',
        (select count(distinct appointment_id) from history
            where is_late_arrival and version_stage = 'status'),
        'appointments', true,
        'Same rule: a late status row never undoes a deletion.',
        'Load each appointment''s changes in the order they happened.',
        'int_appointments__history_known_issue_late_arrivals'

    union all

    select
        18, 'ehr_appointments', 'Rows loaded after the extract',
        (select count(*) from versions where is_loaded_after_extract),
        'versions', true,
        'Kept: some record statuses and deletions from before the extract. The as_of variable can '
            || 'leave them out.',
        'Check the extract cut-off.',
        'stg_ehr__appointment_versions_known_issue_loaded_after_extract'

    union all

    select
        19, 'ehr_appointments', 'Start time stamped in Dhaka time',
        (select count(distinct appointment_id) from versions where is_start_offset_outside_us),
        'appointments', false,
        'Flagged. The clock time is right and only the offset is wrong; correcting it would move no '
            || 'initial assessment to another month.',
        'Take the offset from the clinic''s timezone, not the client''s.',
        'stg_ehr__appointment_versions_known_issue_start_offset_outside_us'

    union all

    select
        20, 'ehr_appointments', 'Past appointment never given a status',
        (select count(*) from appointments where is_awaiting_status),
        'appointments', true,
        'Counted as not completed. Statuses keep arriving for about a month after the close, so a '
            || 'month is final at the next month''s close.',
        'Require a status within a set time after the appointment.',
        null

    union all

    select
        21, 'ehr_appointments', 'Past initial assessment never given a status',
        (select count(*) from assessments where is_awaiting_status),
        'initial assessments', true,
        'As above. Each month''s count shows in first_appointments_monthly.assessments_awaiting_status.',
        'Require a status within a set time after the appointment.',
        'fct_initial_assessments_known_issue_awaiting_status'

    union all

    select
        22, 'ehr_appointments', 'Status changed after it was set',
        (select count(*) from appointments where is_status_corrected),
        'appointments', true,
        'The state as of the as_of variable is used; rpt_monthly_comparison shows how much each month '
            || 'moved after its close.',
        'Keep a change history with a reason for each correction.',
        null

    union all

    select
        23, 'ehr_appointments', 'Deleted appointment still marked Occurred',
        (select count(*) from appointments where is_deleted and status = 'Occurred'),
        'appointments', true,
        'Left out: a deleted appointment isn''t a visit.',
        'Confirm with the EHR team why completed visits get deleted.',
        null

    union all

    select
        24, 'ehr_appointments', 'Booked before the client''s account existed',
        (select count(*) from appointments as a
            join accounts as c
                on c.client_id = a.client_id
            where a.booked_at < c.created_at),
        'appointments', false,
        'Kept as they are; no number uses the account''s creation time.',
        'Check how bookings are attached to accounts created later.',
        null

    union all

    select
        25, 'ehr_appointments', 'Completed visit after the account was archived',
        (select count(*) from appointments as a
            join accounts as c
                on c.client_id = a.client_id
            where a.is_completed and a.start_at > c.archived_at),
        'appointments', false,
        'Kept: archive dates aren''t used in any number.',
        'Keep real archive dates, and reopen an account when the client returns.',
        null

    union all

    select
        26, 'ehr_appointments', 'Returning-client assessment (type 102) with no earlier visit',
        (select count(*) from assessments
            where counts_toward_1ac and is_returning_client_assessment and not has_earlier_completed_visit),
        'initial assessments', true,
        'Counted, and reported as returning. Only the split between new and returning clients changes.',
        'Check how staff choose between types 101 and 102.',
        null

    union all

    select
        27, 'ehr_appointments', 'First-time assessment (type 101) after an earlier visit',
        (select count(*) from assessments
            where counts_toward_1ac and not is_returning_client_assessment and has_earlier_completed_visit),
        'initial assessments', true,
        'Counted, and reported as returning (is_new_client is false).',
        'Check how staff choose between types 101 and 102.',
        null

    union all

    select
        28, 'ehr_appointments', 'Person with more than one completed initial assessment',
        (select count(*) from (
            select person_id from assessments
            where counts_toward_1ac
            group by person_id
            having count(*) > 1
        )),
        'people', true,
        'Counted once a month; is_first_completed_assessment allows a first-ever count.',
        'Agree when a client needs a new initial assessment.',
        null

    union all

    select
        29, 'ehr_appointments', 'Group appointment with no session id',
        (select count(*) from appointments where is_group),
        'appointments', false,
        'None needed for this number.',
        'Add a session id to group appointments.',
        null

    -- EHR appointment types

    union all

    select
        30, 'ehr_appointment_types', 'Two types share the initial_assessment category',
        (select count(*) from appointment_types where is_initial_assessment),
        'types', true,
        'Both count as initial assessments; type 102 is flagged as a returning-client assessment.',
        'Give returning-client assessments their own category.',
        null

    union all

    select
        31, 'ehr_appointment_types', 'Type with no category',
        (select count(*) from appointment_types where cpt_category is null),
        'types', false,
        'None today: no appointment uses it.',
        'Give every type a category.',
        null

    -- CRM exports

    union all

    select
        32, 'crm_contacts', 'Incremental export calls the EHR link ehr_patient_id',
        (select count(*) from contact_versions where export_name = 'incremental'),
        'rows', true,
        'Renamed to ehr_client_id in staging. If the column is renamed again, staging fails to build '
            || 'instead of losing the links.',
        'Keep column names the same in every export.',
        null

    union all

    select
        33, 'crm_contacts', 'Contact with no email and no phone',
        (select count(*) from contacts where has_no_email_or_phone),
        'contacts', false,
        'Kept; no number needs a CRM contact.',
        'Require an email or a phone, as the CRM''s own rule says.',
        'stg_crm__contact_versions_known_issue_no_email_or_phone'

    union all

    select
        34, 'crm_contacts', 'Link to an EHR client that doesn''t exist',
        (select count(*) from contact_links where not is_client_found),
        'contacts', false,
        'Kept and flagged; no number needs a CRM contact.',
        'Check links against the EHR when they are written.',
        'int_clients__crm_contacts_known_issue_client_not_found, '
            || 'stg_crm__contact_versions_known_issue_link_to_missing_client'

    union all

    select
        35, 'crm_contacts', 'EHR account with two CRM contacts',
        (select count(distinct client_id) from contact_links where linked_contact_count > 1),
        'accounts', false,
        'Counted once: numbers count people, not contacts.',
        'Merge duplicate contacts in the CRM.',
        'int_clients__crm_contacts_known_issue_several_contacts_per_client'

    union all

    select
        36, 'crm_contacts', 'Contact linked to a client with another name',
        (select count(*) from contact_links where is_name_mismatch),
        'contacts', false,
        'Flagged; no number needs a CRM contact.',
        'Fix the link in the CRM.',
        'int_clients__crm_contacts_known_issue_name_mismatch'

    union all

    select
        37, 'crm_contacts', 'Contacts created after the extract',
        (select count(*) from contacts where is_created_after_extract),
        'contacts', false,
        'Flagged and kept.',
        'Check the export cut-off.',
        'stg_crm__contact_versions_known_issue_created_after_extract'

    union all

    select
        38, 'crm_contacts', 'updated_at replaced by the full export''s cut-off time',
        (select count(*) from contact_versions
            where export_name = 'full'
                and updated_at = (select max(updated_at) from contact_versions where export_name = 'full')),
        'contacts', false,
        'Not used in any number. Incremental loads can''t rely on it for these contacts.',
        'Keep each contact''s real update time in the export.',
        null

    union all

    select
        39, 'crm_contacts', 'Client with no live CRM contact',
        (select count(*) from accounts where not is_excluded_from_metrics and crm_contact_count = 0),
        'accounts', true,
        'No CRM contact is needed to count, so these clients count.',
        'Create or link a contact for every client.',
        null

    union all

    select
        40, 'crm_contacts', 'Live contact linked to a deleted account',
        (select count(*) from contact_links where is_client_deleted and not is_contact_deleted),
        'contacts', false,
        'Kept; the deleted account is left out of every number.',
        'Close or relink the contact when an account is deleted.',
        null

    -- Across months

    union all

    select
        41, 'ehr_appointments', 'Sharp month-to-month drop in completed initial assessments',
        (select count(*) from monthly_comparison where is_sharp_drop),
        'months', true,
        'Checked: June 2026 is a real dip in intake. Other appointments and the loads were normal.',
        'None: the drop is real.',
        'rpt_monthly_comparison_known_issue_sharp_drops'

)

select
    issue_order,
    source_file,
    issue,
    affected,
    unit,
    can_change_the_number,
    handling,
    fix_at_source,
    watched_by_tests,
    {{ as_of_or_null() }} as as_of
from issues
