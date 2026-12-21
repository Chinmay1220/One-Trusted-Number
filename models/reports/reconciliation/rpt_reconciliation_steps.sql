-- The steps of the two reconciliation bridges, from each team's original query to the definition in
-- docs/definition.md: what each step changes, what kind of change it is, what it counts and why.
-- Fixes to bugs in each query come first, then definition choices, then (for Finance) what changed
-- after its close. rpt_reconciliation_populations builds who is counted after each step, and
-- rpt_reconciliation counts them, so a step that counted nobody would still show, with 0.

select *
from (
    values
    ('Finance', 0, 'Finance''s query', 'starting point', 'accounts',
        'Accounts with a completed initial assessment that started in September in UTC, from each appointment''s latest row loaded by Finance''s close (Oct 3, 12:00 UTC).'),
    ('Finance', 1, 'Months in New York time', 'fix', 'accounts',
        'The glossary reports dates in New York time. In UTC, appointments from 8 pm New York time on Aug 31 fall in September, and those from 8 pm on Sept 30 fall in October.'),
    ('Finance', 2, 'Statuses hidden by out-of-order rows', 'fix', 'accounts',
        'The latest loaded row isn''t always the latest state: an old booking row that loads after the status hides it. The furthest stage loaded is the real state.'),
    ('Finance', 3, 'Test and internal accounts left out', 'fix', 'accounts',
        'Test and internal (@clinic.internal) accounts aren''t clients.'),
    ('Finance', 4, 'People, not accounts', 'definition', 'people',
        'A person with duplicate EHR accounts counts once.'),
    ('Finance', 5, 'Deleted accounts left out', 'definition', 'people',
        'Accounts soft-deleted by the close don''t count. This is the definition at Finance''s close.'),
    ('Finance', 6, 'Visits documented after the close', 'timing', 'people',
        'Statuses recorded or corrected after Finance''s close. The definition makes a month final at the next close.'),
    ('Finance', 7, 'Accounts deleted after the close', 'timing', 'people',
        'Accounts soft-deleted after Finance''s close drop out.'),
    ('Marketing', 0, 'Marketing''s query', 'starting point', 'contacts',
        'CRM contacts linked in the full export whose account''s first completed one-to-one visit, of any type, started in September in New York time, from each appointment''s latest loaded row.'),
    ('Marketing', 1, 'Both CRM exports read correctly', 'fix', 'contacts',
        'The incremental export names the link ehr_patient_id, so combining the files by column name lost every link in it and kept old versions of contacts updated since. Each contact''s latest version is used instead.'),
    ('Marketing', 2, 'Statuses hidden by out-of-order rows', 'fix', 'contacts',
        'The latest loaded row isn''t always the latest state: an old booking row that loads after the status hides it. The furthest stage loaded is the real state.'),
    ('Marketing', 3, 'Deleted appointments aren''t visits', 'fix', 'contacts',
        'The query never checks deletion, so a deleted appointment could be someone''s first visit. Without them, some first visits move into September and a few out of it.'),
    ('Marketing', 4, 'Test and internal accounts left out', 'fix', 'contacts',
        'The query''s internal filter checks CRM emails, which never use @clinic.internal. The EHR account is checked instead.'),
    ('Marketing', 5, 'People, not contacts', 'definition', 'people',
        'A person with two CRM contacts, or contacts on two accounts, counts once.'),
    ('Marketing', 6, 'First visit on any of the person''s accounts', 'definition', 'people',
        'A person''s first visit is the earliest on any of their accounts, and their contact can be on any of them. Someone first seen on another account isn''t new, and someone whose contact is on an account without visits is now found.'),
    ('Marketing', 7, 'Deleted accounts left out', 'definition', 'people',
        'Visits on soft-deleted accounts don''t count.'),
    ('Marketing', 8, 'No CRM contact needed', 'definition', 'people',
        'Visits live in the EHR, and not every client has a CRM contact.'),
    ('Marketing', 9, 'Initial assessments in the month, not first visits', 'definition', 'people',
        'Counting completed initial assessments in September, not first-ever visits, adds returning clients, who had been seen before.')
) as steps (bridge, step_order, step, category, unit, explanation)
