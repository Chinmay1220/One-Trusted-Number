# One trusted number: first appointments

**September 2026 had 394 first appointments completed (1AC): people with a completed initial
assessment, by month in New York time.** Finance's query gives 369 and Marketing's gives 234. Once
each query's bugs are fixed and one definition is applied, both arrive at 394.

| September 2026 | Number |
|---|---|
| Finance's query (EHR accounts) | 369 |
| Marketing's query (CRM contacts) | 234 |
| **1AC: people with a completed initial assessment** | **394** |
| New clients | 374 |
| Returning clients | 20 |
| 1AB: people with an initial assessment booked | 587 |
| Initial assessments still awaiting a status | 43 |
| 1AC as it stood at Finance's close (Oct 3) | 376 |

The brief is kept, unchanged, at the end of this page.

## Deliverables

| Deliverable | Where |
|---|---|
| dbt staging and mart models, with tests | [models/](models/), [tests/](tests/), [macros/](macros/) and [seeds/](seeds/), described under [How it's built](#how-its-built) |
| Reconciliation of the two numbers | [docs/reconciliation.md](docs/reconciliation.md), built from the `rpt_reconciliation` models |
| The definition I'd use | [docs/definition.md](docs/definition.md) |
| Half-page note to the finance lead | [docs/note_to_finance_lead.md](docs/note_to_finance_lead.md) |
| What I'd do next | [What I'd do next](#what-id-do-next) |
| How the feeds would load incrementally | [Loading the feeds incrementally in production](#loading-the-feeds-incrementally-in-production) |

[my_approach.md](my_approach.md) explains how I tackled the problem,
[my_approach_in_plain_english.md](my_approach_in_plain_english.md) tells the same story in plain
English, and [steps.md](steps.md) records each step and how it was checked.

## Run it

You need Python 3.11 or later; I've run it on 3.12 and 3.14. DuckDB and its command-line tool come with
the Python packages, so there's no server or cloud account to set up.

On Windows, clone into a folder whose path is under about 90 characters. dbt writes some files 160
characters deep in the repo. Once a full path reaches 260 characters the build still works, but on a
standard Windows setup PowerShell can't delete the folder.

From the repo folder:

```powershell
python -m venv .venv
.venv\Scripts\activate              # macOS or Linux: source .venv/bin/activate
pip install -r requirements.txt
dbt deps
dbt build
```

If PowerShell refuses to run the activation script, allow scripts for that window only with
`Set-ExecutionPolicy -Scope Process RemoteSigned`, then activate again.

`dbt build` builds every model into `one_trusted_number.duckdb` and runs every test. It finishes with
no errors and 15 warnings. Each warning is a known data problem at today's size, listed in
`rpt_data_quality`, and it fails the build if the problem grows.

To see the results:

```powershell
duckdb one_trusted_number.duckdb -line -c "select * from first_appointments_monthly where month = '2026-09-01'"
duckdb one_trusted_number.duckdb -c "select bridge, step_order, step, added, removed, count_after from rpt_reconciliation order by bridge, step_order"
```

`-line` prints one column per line, so none is hidden in a narrow window.

| To | Run |
|---|---|
| See the data as it stood at a moment, here Finance's close | `dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"`, then `dbt build` to go back to every row |
| Run an original query | `duckdb -f queries/finance_first_appointments.sql`, or the Marketing one. The brief's `duckdb < file` works in bash but not in PowerShell. |
| Prove every custom test can fail | `python validation/prove_tests_can_fail.py`, after a default `dbt build` |
| Browse the models, columns and lineage | `dbt docs generate`, then `dbt docs serve` |
| Recount a month from the raw files, without the models | [analyses/check_first_appointments_from_scratch.sql](analyses/check_first_appointments_from_scratch.sql); how to run it is at the top of the file |

## The definition

**1AC, first appointments completed, is the headline number:** distinct people with a completed
initial assessment that started in the month, by calendar month in New York time.

- **Initial assessment:** type 101 ("Initial Assessment") or 102 ("Initial Assessment - Returning
  Client"), the two types the EHR marks `initial_assessment`.
- **Completed:** status Occurred, and the appointment isn't deleted.
- **People, not accounts:** one person's duplicate EHR accounts count once.
- **Real clients only:** test, internal and deleted accounts are left out.
- **Published with context:** split into new and returning clients, with 1AB (booked) and the
  assessments still awaiting a status alongside.
- **Final at the next close:** a month's number is preliminary at Finance's close and final at the next
  month's close, because visits keep being documented for weeks after they happen.

It's the glossary's 1AC, and it serves both teams: Finance bills completed assessments, and the new
clients Marketing wants to count are its new-client split. It needs only the EHR, the system of record,
so a client without a CRM contact still counts. [docs/definition.md](docs/definition.md) shows
September's number under every option of each choice, with where the choice lives in the code and how
to reverse it.

## How 369 and 234 become 394

| | Finance | Marketing |
|---|---|---|
| Original query | 369 | 234 |
| Bugs fixed | +7 | +133 |
| Definition choices | 0 | +27 |
| Changes after Finance's close | +18 | n/a |
| **Trusted number** | **394** | **394** |

- **Finance's query is close.** It cuts months in UTC instead of New York time (8 added, 1 removed),
  misses 2 completed visits hidden by out-of-order rows in the EHR's load log, and counts 2 test
  accounts. Fixed, it gives 376, the trusted number at Finance's close. Visits documented after the
  close add 19 more, and an account deleted since removes 1.
- **Most of Marketing's gap is one bug.** The incremental CRM export calls its EHR link
  `ehr_patient_id`, so combining the two exports by column name loses every link in it: 109 contacts.
  The query also counts deleted appointments as visits (26 added and 3 removed once they're left out)
  and misses 1 hidden status. Its definition then differs in five ways: contacts instead of people
  (−8), a first visit on one account instead of any (+1, −4), deleted accounts (−1), a CRM contact
  required (+21), and first-ever visits instead of initial assessments (+18).

[docs/reconciliation.md](docs/reconciliation.md) walks through both bridges one step at a time, and
`rpt_reconciliation_changes` lists every person each step adds or removes, by id.

## Decisions and assumptions

- **The extract moment is 2026-11-01 06:00 UTC** (1 am in New York). 2,026 archive dates and 27 CRM
  updates carry exactly that time, and no status or deletion is later. Rows loaded after it, up to
  Nov 21, are kept: 19 of them record a status or a deletion from before it.
- **Finance's close is Oct 3 at 12:00 UTC**, the cut-off in Finance's query. I assumed every month
  closes on the 3rd of the next month at that time.
- **Months are in New York time,** as the glossary says. The database session runs in UTC and every
  New York date is converted explicitly, so the numbers don't depend on the machine.
- **An appointment's state is the furthest stage loaded** (booking, then status, then deletion), not
  its latest row. 246 appointments have a booking row loaded after their status, and 3 have a status
  row loaded after their deletion.
- **Accounts with the same name and birth date that share a phone or an email are one person:** 42,856
  accounts make 42,248 people. Test accounts are never matched. 4 pairs that match only on name and
  birth date stay separate until someone decides them in `seeds/person_match_overrides.csv`; merging
  them wouldn't change September.
- **Left out of every number:** test accounts, other `@clinic.internal` accounts, accounts from the
  moment they're deleted, and deleted appointments. Nothing is dropped: each excluded record keeps a
  flag saying why.
- **An assessment with no status yet isn't completed.** How many are still waiting is shown with every
  month.
- **Returning clients count.** Type 102 is in the EHR's own `initial_assessment` category; it's
  reported in the returning split.
- **No CRM contact is needed.** Visits live in the EHR, and 2,429 real client accounts have no live
  CRM contact.
- **Any build can be pinned to a moment with `as_of`.** Rows loaded later are left out, and an account
  archived or deleted later is still active at that moment.

## How it's built

| Layer | Models | What it does |
|---|---|---|
| Sources | The 5 CSV files, read as text | Every column described, including the incremental CRM export's renamed column, as delivered |
| Staging | `stg_ehr__clients`, `stg_ehr__appointment_versions`, `stg_ehr__appointment_types`, `stg_crm__contact_versions` | One model per file: types cast, phones and emails cleaned, every known problem flagged, no row dropped |
| Intermediate | `int_appointments__history`, `int_appointments__current`, `int_crm_contacts__current`, `int_clients__crm_contacts`, `int_clients__persons` | Each appointment's history and its state at any moment, the CRM exports combined, accounts grouped into people |
| Marts | `dim_clients`, `fct_appointments`, `fct_initial_assessments`, `first_appointments_monthly` | One row per account, appointment and initial assessment, each with the flags a definition needs, and the monthly numbers |
| Reports | `baseline_finance_clients`, `baseline_marketing_contacts`, `rpt_reconciliation` and its three helpers, `rpt_definition_options`, `rpt_monthly_comparison`, `rpt_data_quality` | Both original queries rebuilt unchanged, the bridges, every definition option, every month compared, and the data-quality list |

Staging and intermediate models are views, and marts and reports are tables. The marts and reports hold
ids, never names, birth dates or contact details.

**Tests.** `dbt build` runs 191 data tests and 7 unit tests:

- keys unique and never empty, values in their allowed lists, and every reference resolved
- a test for each rule the numbers rest on, for example: one current state per appointment, the
  baselines still give 369 and 234, the bridges add up and end at the monthly number, and the tables in
  these write-ups match the models
- a threshold at today's size for each known data problem, which warns now and fails if it grows: the
  15 warnings
- unit tests on small made-up cases: late rows, person matching, the new-client rule and month
  boundaries

Every one of the 67 custom tests has been seen to fail: `validation/prove_tests_can_fail.py` breaks
something for each one on a copy and checks that the test catches it. Beyond the tests, an independent
recount from the raw files matched the monthly numbers in every month, both with every row and at
Finance's close, and every table came out the same with the database session in UTC, Tokyo and Los
Angeles time.

## Known data issues

`rpt_data_quality` lists 41 problems in the files, each with its size, whether it can change the
number, how the models handle it, the fix to ask for at the source, and the tests that watch it. These
can change the number:

| Issue | Affected | How the models handle it |
|---|---|---|
| One person with several EHR accounts | 606 people | Grouped into people |
| Possible duplicate accounts waiting for a decision | 4 pairs of accounts | Kept apart until decided in the seed |
| Test accounts in the production EHR | 20 accounts | Left out |
| Other internal accounts (clinic.internal emails) | 75 accounts | Left out |
| Deleted accounts | 294 accounts | Left out from the moment of deletion |
| Booking row loaded after the appointment's status | 246 appointments | The furthest stage counts, not the latest row |
| Status row loaded after the appointment's deletion | 3 appointments | The same rule |
| Rows loaded after the extract | 2,438 versions | Kept; `as_of` can leave them out |
| Past appointment never given a status | 2,786 appointments | Not completed until a status arrives |
| Past initial assessment never given a status | 589 initial assessments | Shown each month as awaiting a status |
| Status changed after it was set | 220 appointments | The state at `as_of` is used; `rpt_monthly_comparison` shows how much each month moved |
| Deleted appointment still marked Occurred | 479 appointments | Left out |
| Returning-client assessment (type 102) with no earlier visit | 67 initial assessments | Counted, as returning |
| Type 101 assessment after an earlier visit | 70 initial assessments | Counted, as returning |
| Person with more than one completed initial assessment | 212 people | Counted once a month |
| Two types share the initial_assessment category | 2 types | Both count; type 102 is flagged as returning |
| Incremental export calls the EHR link ehr_patient_id | 7,916 rows | Renamed in staging; another rename fails the build |
| Client with no live CRM contact | 2,429 accounts | Counted: no contact is needed |
| Sharp month-to-month drop in completed initial assessments | 1 month | Checked: June 2026 is a real dip in intake |

One more, a person matched to more than three accounts, is watched but hasn't happened. The other 21
can't change the number: phone numbers in many formats, 23,428 accounts with no timezone, 913 exact
duplicate rows in the appointments file and archive dates stamped at the extract moment are examples.

## Loading the feeds incrementally in production

Every build reads the whole files, which is quick at this size. In production each feed would land in
a raw table as it arrives, and each model would process only what's new.

| Feed | What arrives | How I'd load it |
|---|---|---|
| `ehr_appointments` | An append-only load log | Append rows by `_loaded_at`, re-reading a short window so rows that commit late aren't missed, and skip exact duplicates by a row hash. Then rebuild the history only for appointments that got a new row, replacing all their versions (delete+insert on `appointment_id`), because a new row can end the previous version or turn out to be late. The current state follows, merged on `appointment_id`. |
| `ehr_clients` | A full snapshot each time. Its `updated_at` can't be trusted: it only repeats the created, archived or deleted time | A dbt snapshot with the check strategy on every column, keyed on `id`, so each account keeps its history. Person matching reruns on the current snapshot; it's cheap, and decisions in the seed carry over. |
| `ehr_appointment_types` | A small lookup | Rebuilt in full on each load, with a snapshot to keep the history of a type's category and billable flag. |
| CRM contacts | A full export, then exports of contacts created or updated since | Land each export as delivered, tagged with its file and date. Staging maps every export's columns to one contract (`ehr_patient_id` becomes `ehr_client_id`) and enforces it, so a renamed or missing column stops the load instead of silently losing links. Merge into current contacts on `id`: the latest `updated_at` wins, and a tie goes to the later export. |
| Month-end numbers | Built from the above | Snapshot `first_appointments_monthly` at each close and at the next close, so the preliminary and final numbers are both kept and the difference between them stays visible. |

A scheduled `dbt build` runs after each load. Source freshness checks on `_loaded_at` and the CRM's
`updated_at` catch a feed that stops, and the known-issue tests alert a named owner when a problem
grows. Because the history keeps every version with when it was valid, the state at any past moment
can still be rebuilt with `as_of`.

## What I'd do next

1. **Get the definition signed off** by the finance and marketing leads, especially whether returning
   clients count and when a month becomes final. [docs/definition.md](docs/definition.md) has every
   choice.
2. **Fix the problems at their source, with their owners:**
   - CRM team: keep `ehr_client_id` in every export under an agreed contract, and give every client a
     linked contact.
   - EHR team: load each appointment's changes in the order they happened, require a status within a
     set time after each visit, flag test and staff accounts, and stop stamping archive dates at the
     extract.
3. **Settle the 4 possible duplicate pairs** with someone who can check the records.
4. **Put it into production:** incremental loads as above, a scheduled build, month-end snapshots, and
   alerts that reach a named owner.
5. **Rebuild Marketing's report on this model:** the 374 new clients, joined to their CRM contacts where
   they have one, so lead reporting starts from the same count.

---

*The original brief follows, unchanged.*

# One trusted number

Finance and Marketing both report "first appointments" for **September 2026**, and their numbers don't
match. Your job is to build a model you'd trust, explain the gap, and recommend a definition.

All data is synthetic. Budget 3–4 hours. Use dbt with DuckDB; no cloud account is needed.

## Deliverables

1. dbt staging and mart models, with tests.
2. A reconciliation of the two numbers below, and the definition you would use.
3. A half-page note to the finance lead explaining the gap.
4. A short list of what you'd do next.


## The two numbers

| Team | Query | How they describe it |
|---|---|---|
| Finance | `queries/finance_first_appointments.sql` | Clients who completed an initial assessment in the month. Pulled at month-end close. |
| Marketing | `queries/marketing_first_appointments.sql` | CRM contacts whose first-ever visit happened in the month. |

Run either one from this directory: `duckdb < queries/finance_first_appointments.sql`

## Sources

Extracts as of 2026-11-01, from two systems:

- **EHR** (electronic health record): the clinical system of record. A client account is created at
  intake, and every appointment is scheduled, attended and documented here. Finance's billing is driven
  by EHR appointments.
- **CRM** (customer relationship management): the marketing and admissions system. A contact is created
  as soon as a prospective client gives us an email or phone number, usually before they have an EHR
  account. When a lead becomes a client, the intake app writes their EHR client id onto the contact.

The two systems are maintained separately. Nothing guarantees that every client has a contact, or that
the two hold the same details for a person.

Treat each file as a raw landing table (a dbt source or seed). You don't need incremental
materializations, but explain in your README how you would handle these feeds incrementally in
production.

### `ehr_clients.csv`

One row per EHR client account.

| Column | Notes |
|---|---|
| id | EHR client id |
| first_name, last_name, dob | |
| email, phone_number | As entered by the client |
| timezone | Client's timezone, if set |
| created_at, updated_at | Account timestamps |
| archived_at | Set when a client is archived (inactive) |
| deleted_at | Soft delete |

### `ehr_appointments.csv`

The raw load log. A new row is written every time the loader sees an appointment change.

| Column | Notes |
|---|---|
| id | Appointment id |
| client_id | EHR client (one row per attendee for group sessions) |
| appointment_type_id | See `ehr_appointment_types.csv` |
| is_group | Group session |
| start | Scheduled start |
| created_at | When the appointment was booked |
| status | Occurred, Cancelled, No-Show, Re-Scheduled, Late Cancellation, or empty (not yet set) |
| status_changed_at | When the status was last set |
| deleted_at | Soft delete |
| _loaded_at | When this row was loaded (UTC) |

### `ehr_appointment_types.csv`

Lookup of appointment types. `cpt_category = 'initial_assessment'` marks a first (intake) assessment.
`is_billable` marks types Finance treats as billable.

### `crm_contacts_*.csv`

CRM contacts. Delivered as a full export taken on 2026-09-14 plus an incremental export of records
created or updated since then.

| Column | Notes |
|---|---|
| id | CRM contact id |
| first_name, last_name | |
| emails, phones | JSON arrays of `{type, email}` / `{type, phone}` |
| ehr_client_id | EHR client id, written once the lead becomes a client |
| external_id | `ehr_<id>` |
| created_at, updated_at, deleted_at | UTC |

## Definitions from our glossary

- **1AB** (first appointments booked): distinct clients with an initial assessment booked in the period,
  counted on the booking date.
- **1AC** (first appointments completed): distinct clients with an initial assessment that occurred in
  the period, counted on the appointment start.
- Report dates in America/New_York.
