# Reconciliation: from 369 and 234 to one number

Both original queries report September 2026. Fix the bugs in each one and apply the definition in
[definition.md](definition.md), and both arrive at the same number: **394 people with a completed initial
assessment in September**, in New York time.

Most of the 135 between the two numbers is a bug in Marketing's query. The second CRM export renames its
link to the EHR, and that alone hides 109 contacts. Finance's query is close: fixing its bugs moves it by
7, to 376, which is the trusted number at Finance's close. The other 18 come from what changed after the
close: 19 more people's visits were documented late, and 1 account was deleted.

| | Finance | Marketing |
|---|---|---|
| Original query | 369 | 234 |
| Bugs fixed | +7 | +133 |
| Definition choices | 0 | +27 |
| Changes after Finance's close | +18 | n/a |
| **Trusted number** | **394** | **394** |

Marketing's query used every row in the files, so it has no after-close step.

Every number here comes from the dbt models: the bridges from `rpt_reconciliation`, and who each step
adds or removes from `rpt_reconciliation_changes`.

## How to read the bridges

- **One change per step.** Fixes to bugs in each query come first, then definition choices, then (for
  Finance) what changed after its close.
- **The unit changes partway.** Finance's query counts EHR accounts and Marketing's counts CRM contacts.
  Both bridges count people from their "people" step on.
- **Added and removed** are counted separately, so a step that adds 8 and removes 1 shows both, not just
  +7.
- **Order matters a little.** A step's size can depend on the steps before it. Putting the bug fixes
  first means each definition choice is measured on corrected data.

## Finance: 369 to 394

| # | Step | Kind | Added | Removed | Count |
|---|---|---|---|---|---|
| 0 | Finance's query | starting point | | | 369 accounts |
| 1 | Months in New York time | fix | 8 | 1 | 376 |
| 2 | Statuses hidden by out-of-order rows | fix | 2 | 0 | 378 |
| 3 | Test and internal accounts left out | fix | 0 | 2 | 376 |
| 4 | People, not accounts | definition | 0 | 0 | 376 people |
| 5 | Deleted accounts left out | definition | 0 | 0 | **376 at Finance's close** |
| 6 | Visits documented after the close | timing | 22 | 3 | 395 |
| 7 | Accounts deleted after the close | timing | 0 | 1 | **394** |

1. **Months in New York time.** The query cuts months in UTC, which in September runs 4 hours ahead of
   New York. 8 assessments on Sept 30 between 8 and 9 pm New York time were October in UTC. 1 on Aug 31
   at 10 pm was September in UTC.
2. **Statuses hidden by out-of-order rows.** The query reads each appointment's latest loaded row. For 2
   accounts, an old booking row loaded after the assessment was marked Occurred, so that latest row had
   no status: appointment 900091013's booking row, for example, loaded about an hour after its Occurred
   row. The models read the furthest stage loaded instead.
3. **Test and internal accounts left out.** 2 test accounts had completed assessments in September.
4. **People, not accounts.** Nobody had completed assessments on two accounts in September, so this
   changes nothing here.
5. **Deleted accounts left out.** None of the accounts had been deleted by the close. After this step the
   bridge equals the definition applied at Finance's close: 376.
6. **Visits documented after the close.** 17 assessments had no status yet at the close and 5 were
   marked No-Show; all 22 are now Occurred. 3 marked Occurred at the close were later changed to
   Cancelled. This is why the definition treats a month as final only at the next close. The same delay
   is why the close falls a few days into the next month: 16 of Finance's 369 counted only because their
   status arrived between Oct 1 and the close. Without its cut-off, on all the data, Finance's own query
   gives 387.
7. **Accounts deleted after the close.** 1 account was soft-deleted after the close.

## Marketing: 234 to 394

| # | Step | Kind | Added | Removed | Count |
|---|---|---|---|---|---|
| 0 | Marketing's query | starting point | | | 234 contacts |
| 1 | Both CRM exports read correctly | fix | 109 | 0 | 343 |
| 2 | Statuses hidden by out-of-order rows | fix | 1 | 0 | 344 |
| 3 | Deleted appointments aren't visits | fix | 26 | 3 | 367 |
| 4 | Test and internal accounts left out | fix | 0 | 0 | 367 |
| 5 | People, not contacts | definition | 0 | 8 | 359 people |
| 6 | First visit on any of the person's accounts | definition | 1 | 4 | 356 |
| 7 | Deleted accounts left out | definition | 0 | 1 | 355 |
| 8 | No CRM contact needed | definition | 21 | 0 | 376 |
| 9 | Initial assessments in the month, not first visits | definition | 18 | 0 | **394** |

1. **Both CRM exports read correctly.** The incremental export calls its link `ehr_patient_id`, not
   `ehr_client_id`. Combining the files by column name left the link empty on every incremental row, so
   the query saw only links in the Sept 14 full export. 58 contacts were linked to their EHR account
   after Sept 14, and 51 were created after it. Using each contact's latest version removes no one.
2. **Statuses hidden by out-of-order rows.** The same problem as Finance's step 2, for 1 contact.
3. **Deleted appointments aren't visits.** The query never checks deletion. For 26 contacts the earliest
   "visit" was a deleted appointment from before September, which hid their real first visit in
   September. For 3, it was a deleted September appointment, and their real first visit was in October.
   Whether those deleted appointments took place is uncertain; the evidence is in
   [definition.md](definition.md#7-deleted-appointments-dont-count).
4. **Test and internal accounts left out.** The query's filter looks for `@clinic.internal` in CRM
   emails, which never contain it. Checking the EHR account instead removes no one here.
5. **People, not contacts.** 8 people had two CRM contacts linked to the same account.
6. **First visit on any of the person's accounts.** 4 people had a September first visit on a duplicate
   account but were first seen months earlier on another, so they aren't new. 1 person's contact sits on
   an older account with no visits, while their first visit, in September, is on a newer one.
7. **Deleted accounts left out.** 1 person's only account was soft-deleted (the same account as Finance's
   step 7).
8. **No CRM contact needed.** 21 people had their first visit in September but have no contact in either
   CRM export.
9. **Initial assessments in the month, not first visits.** 18 people had a completed initial assessment
   in September after an earlier visit: returning clients. Everyone whose first visit was in September
   had an assessment in September, so nobody drops out. These 18, plus 2 people booked as returning
   clients (type 102) with no earlier visit on record, are the 20 returning clients in definition.md.

## How the bridges are checked

`dbt build` runs `assert_reconciliation_bridges_hold`, which fails if any of these breaks:

- **Each bridge starts from exactly what its query counts.** The query's 369 accounts and 234 contacts
  are compared one by one, not just the totals.
- **Steps are complete.** They run 0, 1, 2… without gaps, every step counts someone, and each counts
  what its unit says.
- **Every step adds up.** Its count is the previous count plus the people it added, minus those it
  removed, as listed in `rpt_reconciliation_changes`.
- **Both bridges end at the trusted number.** That's the 1AC in `first_appointments_monthly`. With
  `as_of` at Finance's close, Finance's step 5 must equal that build's 1AC (376).

The bridges always explain September 2026 and don't change with `as_of`.

## Seeing who moved

After `dbt build`, the tables are in `one_trusted_number.duckdb`. `rpt_reconciliation_changes` lists
every person each step adds or removes, with the contacts, accounts or person counted for them before
and after. It holds ids only. For example, with the DuckDB command-line tool from the project
environment:

```powershell
duckdb one_trusted_number.duckdb -c "select * from rpt_reconciliation order by bridge, step_order"
duckdb one_trusted_number.duckdb -c "select * from rpt_reconciliation_changes where bridge = 'Marketing' and step_order = 6"
```
