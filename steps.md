# Steps taken

A running record of what I've done on this project, in order, and what each step produced. I add each
step here as I finish it. [my_approach.md](my_approach.md) explains the reasoning behind the steps.

Counts in sections 2 and 3 come from my initial profiling in DuckDB. The dbt project recomputes the ones
that matter in its models and data-quality report.

## 1. Read the brief

The brief asks for four deliverables: dbt staging and mart models with tests, a reconciliation of the
two numbers with a recommended definition, a half-page note to the finance lead, and a short list of next
steps. The README must also explain how the feeds would be loaded incrementally in production.

Two glossary definitions matter most:

- **1AB** (first appointments booked): distinct clients with an initial assessment booked in the period,
  counted on the booking date.
- **1AC** (first appointments completed): distinct clients with an initial assessment that occurred in
  the period, counted on the appointment start.

Dates are reported in America/New_York.

## 2. Profiled the five data files

I read every file as plain text, so nothing was silently converted, and checked each one in five parts:
what it is, what each column means, size and format, a value-by-value check, and an overall verdict.

### `ehr_clients.csv`: one row per EHR client account

- 42,856 rows, 11 columns.
- 610 people hold 1,222 accounts between them: duplicate accounts for the same person.
- 95 accounts use `@clinic.internal` addresses: 20 test accounts and 75 with ordinary names.
- 2,026 archive dates are all stamped at the moment of the extract, so they aren't real archive dates.
- 50 clients have the timezone `Asia/Dhaka`.
- 7 creation times fall inside the hour skipped when clocks sprang forward (Mar 9, 2025 and Mar 8,
  2026).
- Phone numbers come in many formats; all 42,326 convert cleanly to `+1XXXXXXXXXX`.
- `updated_at` only ever copies the created, archived or deleted time.

### `ehr_appointments.csv`: the appointment load log

- 182,903 rows, 10 columns, covering 93,961 appointments. The loader writes a new row each time it sees
  a change.
- 913 rows are exact duplicates.
- 246 appointments have rows loaded out of order. For 244 of them the latest row shows an empty status,
  hiding the real one; 8 of those are completed visits. (Build step 5 found 3 more, where a status row
  loaded after the deletion: 249 in all.)
- 3,030 past appointments were never given a status. (Build step 6 showed the real number is 2,786: the
  other 244 have a status that out-of-order rows hid, which step 5 recovers.)
- 590 appointments are deleted, and 476 of them are marked as completed. (Build step 5 showed that 3
  appointments that looked restored are deleted: 593 and 479.)
- 220 statuses were corrected after the fact, so counts depend on when you look.
- 2,455 rows were loaded after the extract date.
- 224 appointments are stamped in Dhaka time.
- There is no group session ID.

### `ehr_appointment_types.csv`: appointment type lookup

- 8 rows, 5 columns.
- Types 101 ("Initial Assessment") and 102 ("Initial Assessment - Returning Client") both carry
  `cpt_category = 'initial_assessment'`, so the category alone can't tell them apart.
- Type 601 has no category and is never used.

### `crm_contacts_full_2026-09-14.csv`: full CRM export taken Sep 14, 2026

- 52,983 rows, 10 columns.
- 2,340 EHR clients have no contact.
- 83 contacts link to EHR clients that don't exist.
- 114 clients were also entered as a separate, unlinked lead.
- 277 contacts have no email and no phone.
- 4,072 `updated_at` values were replaced by the export's cut-off time.

### `crm_contacts_incremental_2026-09-15_2026-10-31.csv`: contacts created or updated after the full export

- 7,916 rows, 10 columns.
- The EHR link column is named `ehr_patient_id`, not `ehr_client_id`, on every row.
- 123 new contacts duplicate an existing contact.
- 147 EHR clients created in this window have no contact in either export.
- 21 contacts were created after the extract.

For `ehr_clients.csv` I also listed how the data could be improved. That led to doing all cleanup in
dbt, on top of the untouched raw files, rather than editing the files.

## 3. Took apart the two queries

I re-ran each query one filter at a time and traced individual records through it.

### Finance: 369

| Filter | Kept |
|---|---|
| All appointment rows | 182,903 rows |
| Loaded by the close (Oct 3, 12:00 UTC) | 168,648 rows |
| Latest row per appointment | 85,513 appointments |
| Initial assessment types (101, 102) | 11,460 |
| Status `Occurred` | 6,673 |
| Not deleted | 6,517 |
| Started in September, by UTC | 370 |
| Distinct clients | **369** |

What I found:

- **The UTC month shifts the edges.** One assessment on the evening of Aug 31 (New York time) is
  counted, and 8 on the evening of Sept 30 are missed.
- **The close snapshot misses late statuses.** After Oct 3, 16 September assessments went from empty to
  `Occurred` and 5 from `No-Show` to `Occurred`, while 3 went from `Occurred` to `Cancelled`.
- **Out-of-order rows hide 2 completed September assessments.**
- **The 369 includes 2 internal or test accounts and 1 deleted client.**
- **17 of the 369 weren't first-time clients.** They had a returning-client assessment (type 102) or an
  earlier completed assessment.
- **It counts accounts, not people.** 20 of the 369 have a duplicate EHR account.

### Marketing: 234

The query builds a list of linked CRM contacts and a list of each client's first completed visit, then
joins them.

| Filter | Kept |
|---|---|
| CRM rows, both exports combined by column name | 60,899 rows |
| With an `ehr_client_id` (all from the full export) | 37,548 |
| Not deleted | 37,514 contacts (37,499 clients) |
| Latest row per appointment, no cut-off | 93,961 appointments |
| Completed one-to-one visits, any type | 50,218 visits, 6,719 clients |
| Contacts joined to a client with a completed visit | 5,797 contacts |
| First completed visit in September, New York time | **234** contacts (229 clients) |

What I found:

- **The renamed column drops 5,572 links.** Every link in the incremental export is lost, including
  2,935 contacts linked only there.
- **Of the 359 clients whose first completed one-to-one visit was in September, 229 are counted.** 107
  are missed because their link is only in the incremental export, and 23 have no CRM contact.
- **Deleted appointments count as visits.** 7 counted clients' first visit was deleted.
- **It counts contacts, not people.** 5 clients are counted twice.
- **It counts any first visit, not just initial assessments**, and uses every row, including the 2,455
  loaded after the extract.

### Where the gap comes from

The biggest single cause is the renamed CRM column, which keeps 107 September clients out of Marketing's
number. The other bugs (the UTC month, deleted visits counted as visits, statuses hidden by out-of-order
rows) are smaller, and some of the gap comes from definition choices, such as initial assessments versus
any first visit. Build step 8 measures every cause, in order.

## 4. Considered ways to solve it

I listed thirteen options:

- **Fix the queries:** patch both queries (A), or replace them with one shared query (B).
- **Build a pipeline:** a dbt project (C), a Python pipeline (D), logic in a BI tool (E), or a monthly
  spreadsheet (F).
- **Add to a pipeline:** a metrics layer (G), point-in-time history (H), identity resolution (I), data
  contracts (J), or a scheduled pipeline (K).
- **Change what the fix is:** fix the problems at their source (L), or publish two clearly named numbers
  with a bridge between them (M).

I chose the dbt project (C), with the point-in-time setting (H), grouping accounts into people (I),
contract-style column checks (J) and a bridge for each team's number (M) built in. Fixing the source
systems (L) and scheduling (K) go on the next-steps list.

## 5. Planned the build

I split the build into eleven steps, each ending with a check (listed in
[my_approach.md](my_approach.md#4-build-in-small-checked-steps)). I also listed what matters beyond the
deliverables: proving the numbers before changing them, separating facts from assumptions and decisions,
open questions for the business, privacy, reproducibility, and ownership after handover.

The work happens on the `dbt-project` branch, with one commit per finished step.

## 6. Build step 1: set up the project (done)

**What I did**

- Created the `dbt-project` branch from `main`.
- Created a Python 3.12 virtual environment in `.venv`.
- Pinned versions in `requirements.txt`:

  | Package | Version | Why |
  |---|---|---|
  | dbt-core | 1.12.8 | Newest dbt Core release |
  | dbt-duckdb | 1.12.0 | Newest DuckDB adapter for dbt |
  | duckdb | 1.5.6 | Latest patch of the 1.5 line used for the profiling; 2.0 is a new major version |
  | duckdb-cli | 1.5.6 | DuckDB's command-line tool, to run `queries/*.sql` as the brief describes |

- Added the project configuration:
  - `dbt_project.yml`: staging and intermediate models build as views, marts and reports as tables,
    and dbt's anonymous usage tracking is off.
  - `profiles.yml`: connects to a local DuckDB file, `one_trusted_number.duckdb`. It sits in the repo
    so the project runs from a fresh clone.
  - `packages.yml` and `package-lock.yml`: dbt_utils, locked at 1.4.2.
  - `.gitignore`: keeps the virtual environment, dbt's output folders, logs and the DuckDB file out of
    git.
- Defined four project variables:

  | Variable | Value | Meaning |
  |---|---|---|
  | `extract_at` | 2026-11-01 06:00 UTC | When the extracts were taken, inferred from records stamped at exactly that moment |
  | `as_of` | same as `extract_at` (empty since build step 5: no cut-off) | The moment the models reflect; set it to Finance's close to see the data as it stood then |
  | `report_tz` | America/New_York | Reporting timezone, per the glossary |
  | `report_month` | 2026-09-01 | The month being reconciled |

- Created the folders: `models/staging`, `models/intermediate`, `models/marts`, `models/reports`,
  `macros`, `seeds`, `tests` and `analyses`.

**Commands** (PowerShell, from the repo folder)

```powershell
py -3.12 -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
dbt --version   # should show Core 1.12.8 and the duckdb plugin 1.12.0
dbt deps
dbt debug
```

On macOS or Linux, create and activate the environment with `python3.12 -m venv .venv` and
`source .venv/bin/activate`.

**Checks**

- `dbt debug`: all checks passed, using the repo's `profiles.yml`, and the connection to DuckDB works.
- `dbt deps`: installed dbt_utils 1.4.2.
- `dbt parse`: passes. Its one warning, that the layer settings don't apply to any models yet, is
  expected until step 4 adds models.
- The DuckDB command-line tool runs SQL files with `duckdb -f file.sql`. That form also works in
  PowerShell, which doesn't support the brief's `duckdb < file.sql`.
- The data files, both queries and the README are unchanged.

## 7. Build step 2: connect the five files as sources (done)

**What I did**

- Declared each CSV as a dbt source, in two files:
  - `models/staging/ehr/_ehr__sources.yml`: source `ehr`, with `ehr_clients`, `ehr_appointments`
    and `ehr_appointment_types`.
  - `models/staging/crm/_crm__sources.yml`: source `crm`, with `crm_contacts_full` and
    `crm_contacts_incremental`.
- Pointed each source at its file with dbt-duckdb's `external_location` setting. For example,
  `{{ source('ehr', 'ehr_clients') }}` compiles to `read_csv('data/ehr_clients.csv', all_varchar = true)`.
  The EHR files share one pattern, `data/{name}.csv`. Each CRM table names its dated file, so the table
  names stay the same when a new export arrives.
- Read every file as text (`all_varchar = true`), the same way the two original queries read them.
  Nothing is converted on the way in; the staging models (step 4) cast each column explicitly.
- Listed and described every column: what it holds, its format, and any known quirk. For example,
  `ehr_clients.updated_at` never reflects edits, and the incremental CRM export names the EHR link
  `ehr_patient_id`.
- Documented `ehr_patient_id` as delivered. Mapping it to `ehr_client_id` is a staging job (step 4).

**Commands**

```powershell
dbt parse
dbt ls --resource-type source
dbt show --inline "select count(*) from {{ source('ehr', 'ehr_clients') }}"
```

**Checks**

- All five sources resolve to the right file, checked in dbt's compiled manifest
  (`target/manifest.json`).
- Every row comes through dbt:

  | Source | Rows |
  |---|---|
  | `ehr.ehr_clients` | 42,856 |
  | `ehr.ehr_appointments` | 182,903 |
  | `ehr.ehr_appointment_types` | 8 |
  | `crm.crm_contacts_full` | 52,983 |
  | `crm.crm_contacts_incremental` | 7,916 |

  The two CRM exports hold 60,899 rows between them.
- A short script compared the documented columns with each file's header. They match exactly, with the
  same names in the same order, and every column is read as text and has a description. This check
  becomes a permanent dbt test with the other tests.
- `dbt parse` passes. Its only warning is still the expected one about layers with no models yet.

## 8. Build step 3: reproduce 369 and 234 (done)

**What I did**

- Ran both original query files, unchanged, with the DuckDB command-line tool, as the brief describes.
- Rebuilt both queries as dbt models in `models/reports/baseline/`:
  - `baseline_finance_clients`: one row per client that Finance's query counts.
  - `baseline_marketing_contacts`: one row per contact that Marketing's query counts, with its EHR
    client id.
- Kept the logic unchanged. The models read the raw sources directly, not the staging models, so
  nothing in the cleaning can change their result. Only three things differ from the original files:
  1. The `read_csv(...)` calls are `source()` references. For Finance they compile to exactly the same
     calls. Marketing's original reads both CRM exports in one call with `union_by_name = true`; the
     model combines the two sources with `UNION ALL BY NAME`, which matches columns by name the same
     way. The incremental export's links therefore still land in the ignored `ehr_patient_id` column.
  2. The final select returns the clients or contacts each query counts, instead of the count, so the
     reconciliation can show exactly who moves at each step. Counting the rows gives the original
     number.
  3. The trailing semicolon is gone, as dbt requires.
- Added tests: `client_id` and `contact_id` are unique and never null, and
  `tests/assert_baselines_reproduce_original_queries.sql` fails unless the models give 369 and 234.

**Commands**

```powershell
duckdb -f queries/finance_first_appointments.sql     # bash or cmd: duckdb < queries/...
duckdb -f queries/marketing_first_appointments.sql
dbt build
```

**Checks**

| Team | Original file, DuckDB command-line tool | dbt model |
|---|---|---|
| Finance | 369 | 369 clients |
| Marketing | 234 | 234 contacts (229 distinct clients) |

- `dbt build`: all 7 pass: both models, the uniqueness and not-null tests, and the reproduction test.
- A diff of each compiled model against its original file, ignoring comments and blank lines, shows
  only the changes listed above.
- The only warning is the expected one about layers with no models yet, now staging, intermediate and
  marts.

## 9. Build step 4: staging models (done)

**What I built**

One staging model per source, in `models/staging/`. Each renames, casts and cleans its file, and flags
known problems instead of dropping rows.

| Model | Rows | What it does |
|---|---|---|
| `stg_ehr__clients` | 42,856 | Parses dates and timestamps, lowercases emails, and normalizes phones to `+1XXXXXXXXXX` with the extension kept separately. Flags internal and test accounts, deleted and archived accounts, bulk-stamped archive dates, accounts created after the extract, and missing or non-North-American timezones. |
| `stg_ehr__appointment_versions` | 181,990 | Removes the 913 exact duplicate rows and parses every timestamp to an exact instant. Adds the start and booking date and month in New York time. Flags deleted versions, versions loaded after the extract, and starts recorded in Dhaka time. |
| `stg_ehr__appointment_types` | 8 | Types the flags, and marks the initial assessments (101, 102) and the returning-client assessment (102). |
| `stg_crm__contact_versions` | 60,899 | Combines both CRM exports with an explicit column list, mapping `ehr_patient_id` to `ehr_client_id`. Unpacks emails and phones from JSON. Flags linked, deleted and contact-less rows, and contacts created after the extract. |

Shared rules live in macros:

- `macros/timestamps.sql`: parse EHR and UTC timestamps, take dates and months in the reporting timezone,
  and the extract moment.
- `macros/phones.sql`: phone normalization and extensions.

Two project settings changed:

- `profiles.yml`: the DuckDB session timezone is pinned to UTC (see the first problem below).
- `dbt_project.yml`: every test keeps its failing rows in the database (schema `main_dbt_test__audit`),
  so warnings can be inspected, not just counted.

**Tests**

- Keys are unique and never null, status and export names take only known values, and every
  appointment's client and type exist.
- Rules that must always hold:
  - every phone number normalizes
  - a status and its change time are set together
  - `external_id` matches the EHR link
  - CRM phones are `+1` and 10 digits
  - only types 101 and 102 are initial assessments, since a new one changes the metric and needs a
    decision first
  - an appointment's `is_group` matches its type's
- Eight known problems warn at today's count, and fail the build if they grow:

  | Known problem | Count |
  |---|---|
  | Archive dates stamped at the extract moment | 2,026 clients |
  | Clients created after the extract | 9 |
  | Client timezone set to Asia/Dhaka | 50 clients |
  | Appointment versions loaded after the extract | 2,438 |
  | Appointment starts recorded in Dhaka time | 428 versions |
  | CRM links to EHR clients that don't exist | 92 versions |
  | Contacts with no email and no phone | 315 versions |
  | Contacts created after the extract | 21 |

**Problems found and fixed while building**

- **Results depended on the machine's timezone.** DuckDB's session timezone defaults to the computer's
  (America/New_York here), and some date functions use it silently. I pinned the session to UTC and
  convert to New York explicitly in macros. The New York dates came out identical under UTC, Los Angeles
  and Tokyo sessions.
- **"test" in a name doesn't mean a test account.** One real client's email starts with "test". Test
  accounts are matched on their exact pattern, `ops-testing+N@clinic.internal`, instead.
- **JSON operator precedence.** In DuckDB, `j->>'email' = ''` means `j->>('email' = '')`. The models
  unpack JSON with a typed `from_json` instead of comparing `->>` results.
- **Two DuckDB syntax details.** `%z` doesn't accept a trailing `Z`, so UTC timestamps are parsed
  explicitly. List lambdas use the newer `lambda x:` form, because the arrow form is deprecated.
- **Marketing's internal-email filter removes nobody.** No CRM contact has a `@clinic.internal` email,
  so internal accounts can only be identified on the EHR side.

**Commands**

```powershell
dbt build
dbt docs generate
```

**Checks**

- Row counts as in the table above, with 93,961 distinct appointments and 56,827 distinct contacts.
- Nothing is lost in parsing: column by column, every non-empty raw value has a parsed value.
- Flag counts match the profiling. For example: 95 internal accounts, 20 test accounts, 2,026
  bulk-stamped archive dates, and 42,326 normalized phones.
- Boundary records: 900089266 (Aug 31, 7 pm Pacific) lands in August, and 900091027 (Sept 30, 8 pm New
  York) lands in September.
- Cleaned EHR values agree with the CRM's copy across 43,028 linked pairs. The exceptions are 1 phone,
  from a contact linked to the wrong person, and 47 emails, where the same people use different
  addresses.
- `dbt build`: 42 pass, 8 warn (the known problems above), 0 errors. Both baselines still give 369 and
  234 with the UTC session.
- `dbt docs generate` succeeds, and every column of every model is documented.

## 10. Build step 5: intermediate models (done)

**What the data showed first**

I profiled the history behind each model before writing it:

- **Each appointment version is a snapshot taken right after one event**: the booking, a status being
  set, or the deletion. Every version loads 5 minutes to 7 hours after its own event, never before it.
  All 93,961 appointments have exactly the versions this predicts: one booking, one per status, and one
  deletion if deleted.
- **So when versions load out of order, the stage is right and the load order is wrong.** 246 booking
  rows loaded after the appointment's status; for 244 of them that empty row is the latest, hiding the
  status. 3 status rows loaded after the appointment's deletion, making a deleted appointment look
  restored. The earlier analysis had counted those 3 as restored. They're deleted: unlike every other
  deleted appointment, they had no status row loaded before the deletion, so the late row is that
  status row.
- **Statuses are always corrected in load order** (220 corrections: 144 No-Show to Occurred, 76
  Occurred to Cancelled). An appointment's client, type, start and booking time never change between
  versions.
- **Rows keep arriving after the extract moment**: 2,438 versions, loaded up to Nov 21. 2,419 are
  bookings made after the extract, but 18 record statuses and 1 a deletion that happened before it.
  Cutting at the extract would hide those 19 real outcomes, one of them a September visit.
- **Duplicate accounts**: 610 groups of accounts share a name and date of birth (608 pairs and 2 trios,
  1,222 accounts). 606 of them also share a phone or an email; in the other 4, one account has no phone
  and the emails differ. There are no other near-matches: no accounts share a phone or email and a
  birth date under different names, or a name and contact details under different birth dates. The 20
  test accounts share one name, birth date and phone.
- **CRM exports**: 4,072 contacts appear in both, and the incremental version is always the newer one.
  Between the exports, links are only added (617 contacts), never removed or changed, and names, emails
  and phones never change.

**What I built**

Five intermediate models in `models/intermediate/`, and one seed:

| Model | Rows | What it does |
|---|---|---|
| `int_appointments__history` | 181,990 | Every version, with the stage it records (booking, status or deletion), a late-arrival flag and the period it was current (`valid_from`, `valid_to`). A version that records an earlier stage than one already loaded is a late arrival: kept and flagged, but never current. |
| `int_appointments__current` | 93,961 | Each appointment's state as of `as_of`: the version current at that moment. Adds the version count, when the appointment first loaded, whether taking the latest row would show the wrong state (`is_out_of_order`), and whether the status was corrected. |
| `int_crm_contacts__current` | 56,827 | Each contact's latest version across both exports. A tie would go to the incremental export. |
| `int_clients__persons` | 42,856 accounts, 42,248 people | Groups duplicate accounts into people: same first name, last name and date of birth, plus a shared phone or email. Test accounts are never matched. The person id is the lowest client id in the group, which is the person's earliest account. |
| `int_clients__crm_contacts` | 40,483 | One row per current contact that links to an EHR client, with the person behind it. Flags: client not found, client deleted, contact deleted, name mismatch, and how many contacts link to the same client. |
| `person_match_overrides` (seed) | 4 | Manual match decisions: `same_person`, `different_people` or `pending`. It lists the 4 pairs that match only on name and birth date as pending, so they count as separate people until someone decides. |

**Setting changed**

- `as_of` is now empty by default, which means every row in the files. Step 1 had set it to the
  extract moment, but that cut-off hides the 19 outcomes above.
- The new `as_of()` macro gives `infinity` when the variable is empty. A value that is set is checked
  when the SQL compiles: it must be a timestamp with its UTC offset, such as `2026-10-03 12:00:00+00`,
  or every dbt command stops with a clear message.

**Tests**

- Keys are unique and never null, every appointment loaded by `as_of` has exactly one current row,
  every account appears once in the persons model, and every link to an existing client carries its
  person.
- Rules the current-state logic relies on, which fail the build if broken:
  - every late arrival is an old snapshot. A late version that repeats one already loaded, or a status
    set after the deletion it arrived after, would be a real reversal (a cleared status or a restored
    appointment), which the rule would wrongly ignore
  - statuses load in the order they were set
  - an appointment's client, type, start and booking time never change between versions
  - the current state is the furthest stage loaded
  - pairs decided as different people, or still pending, never end up as one person
- Known problems and open items warn:

  | Warning | Count |
  |---|---|
  | Versions that arrived late | 249 |
  | Current contacts linked to EHR clients that don't exist | 88 |
  | Clients with two linked contacts | 17 (34 contacts) |
  | Contact whose name differs from its linked client's | 1 |
  | Match decisions pending | 4 pairs |
  | People with more than three accounts, a guard against bad matches | 0 |

**Problems found and fixed while building**

- **Cutting at the extract hid real statuses.** `as_of` now defaults to no cut-off, as described above.
- **A malformed `as_of` passed `dbt run` silently.** DuckDB creates a view without evaluating it, so a
  bad cast only failed when the view was queried. The macro now checks the value at compile time. It
  also requires the UTC offset, so the value can't be read in the session's timezone.
- **Ordering versions by load time is wrong, and so is ordering them by event time.** 18 statuses were
  set before their appointment's booking time, so ordering by event time could rank a booking row above
  its status. Ordering by stage avoids both problems.
- **The 3 "restored" appointments are deleted.** The earlier analysis is corrected in section 2.
- **Test accounts would have merged into one person.** They're kept out of matching.
- **I proved each new rule test can fail.** On a copy of the database, I broke each rule once (a
  restored appointment, a late status set after the deletion, a status loaded after a newer one, a
  current row at an earlier stage, a missing current row, a merged pending pair, a changed start). Each
  test returned rows.

**Commands**

```powershell
dbt build
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"   # the state at Finance's close
```

**Checks**

- **Independent recomputation:** I recomputed the current state, the persons and the current contacts
  separately. They match the models with 0 differences, for the current state both by default and at
  Finance's close.
- **Fixed appointments:** 900091013 and 900091492 now show Occurred, 2 of the 8 completed visits that
  were hidden. 900064103, 900067968 and 900091155 are deleted.
- **Out of order:** taking the latest row shows the wrong state for 247 appointments (244 hidden
  statuses and 3 undone deletions), or 233 at Finance's close.
- **At Finance's close:** there are 85,513 current appointments, the same number of appointments
  Finance's query sees, and every test passes.
- **People:** 606 people hold more than one account (604 with two, 2 with three), so 1,214 accounts
  become 606 people. Each person's id is their earliest account. The pending pairs and the test
  accounts stay separate.
- **CRM:** 40,483 contacts are linked. 88 link to clients that don't exist, 61 are deleted, 281 link to
  deleted clients, and 1 links to a client with a different name. 355 people are linked through more
  than one of their accounts.
- **Machine independence:** all five models give identical results under UTC, Los Angeles and Tokyo
  sessions.
- **`dbt build`:** 87 pass, 13 warn (the 8 from step 4 and the 5 above), 0 errors. The baselines still
  give 369 and 234.
- **Docs:** `dbt docs generate` succeeds, and every column of every new model and the seed is
  documented, in order.

## 11. Build step 6: marts (done)

**What the data showed first**

- **The assessment type and the visit history don't always agree.** Of September's 394 counted
  assessments, 374 are type 101 (Initial Assessment) with no earlier completed visit. 7 are type 101
  although the person had an earlier visit, 4 of them on another of their accounts. 2 are type 102
  (returning client) with no earlier visit, and 11 are type 102 after an earlier visit. Across all
  months the split is 6,541, 70, 67 and 149.
- **Deleted accounts:** 294 accounts are deleted. 60 of them were deleted after Finance's close, 46 of
  those at the bulk extract stamp. 242 completed visits took place after their account was deleted, none
  of them assessments.
- **Starts stamped in Dhaka time:** all 224 appointments with a Dhaka offset belong to clients whose
  timezone is `Asia/Dhaka`. They all start between 8 am and 8 pm on a Dhaka clock, like 99.8% of
  the other appointments on their local clock, but 185 of them fall outside those hours in New York
  time. So the clock time looks right and only the offset is wrong. Reading the clock time as New York
  time would move no initial assessment to another month (3 to another date), so I flag them instead of
  changing the time.

**What I built**

Four marts in `models/marts/`, built as tables:

| Model | Rows | What it does |
|---|---|---|
| `dim_clients` | 42,856 accounts, 42,248 people | One row per account: its person, its status as of `as_of`, its flags and CRM contacts, and whether it's left out of the metrics and why. Left out: 20 test accounts, 75 other internal accounts and 292 deleted accounts. |
| `fct_appointments` | 93,961 | One row per appointment in its state as of `as_of`, with its type, its person, and its start and booking dates and months in New York time. Flags: completed (Occurred and not deleted), awaiting a status, out of order, status corrected, loaded after the extract, Dhaka offset. |
| `fct_initial_assessments` | 12,243 | One row per initial assessment, in any status, with every flag a definition needs: an earlier completed visit, the person's first completed assessment, new client, account exclusions, pending match, CRM contact. The proposed rule is in `counts_toward_1ac`, `counts_toward_1ab` and `is_new_client`, with the reason whenever an assessment doesn't count. |
| `first_appointments_monthly` | 43 months | One row per New York calendar month: 1AC, new-client 1AC and 1AB as distinct people, assessments still awaiting a status, what each exclusion removed, whether the month is complete, the `as_of` used and how recent the data is. |

The marts carry ids only: no names, birth dates, emails or phones.

The proposed rule, to be confirmed in step 7:

- **1AC:** a completed initial assessment (Occurred, not deleted), on an account that isn't test,
  internal or deleted, counted as distinct people in the month of the start, New York time.
- **New-client 1AC:** of those, a type 101 assessment with no earlier completed visit of any type on any
  of the person's accounts.
- **1AB:** an initial assessment booked in the month, not deleted, on such an account, whatever its
  status, counted as distinct people in the month of booking.

I also added `analyses/check_first_appointments_from_scratch.sql`. It recomputes a month's 1AC,
new-client 1AC and 1AB from the raw files with plain SQL, using none of the models or macros, so the
marts can be checked against logic written separately. It takes the same `as_of`.

**Tests**

- `dim_clients`: one row per staging account. An account is left out exactly when it has a reason, and
  status and reason values come from fixed lists.
- `fct_appointments`: one row per current appointment. Completed means Occurred and not deleted, and
  every appointment's account exists in `dim_clients`.
- `fct_initial_assessments`: every initial assessment appears exactly once, and an assessment counts
  exactly when it has no exclusion reason. One that counts toward 1AC also counts toward 1AB. The type
  is 101 or 102, and reasons come from fixed lists.
- `first_appointments_monthly`: one row per month, and new-client 1AC never exceeds 1AC.
- Known problem, a warning: 589 assessments started before the extract but have no status (44 in
  September). It fails the build if the number grows.

**Problems found and fixed while building**

- **The view at Finance's close used deletions that happened later.** With `as_of` at the close, the 60
  accounts deleted after it were already left out. For example, assessment 900089583, completed in
  September on account 98050370, didn't count, although that account was only deleted at the extract
  stamp. `dim_clients` now applies `as_of` to archive and deletion dates, and so does the client-deleted
  flag on CRM links. At the close, September becomes 376 for 1AC (was 375), 356 for new-client 1AC (was
  355) and 589 for 1AB (was 588). The default view doesn't change.
- **I checked person matching for the same problem.** For all 41,041 accounts that existed at the
  close, matching with or without the accounts created later gives the same person, so matching keeps
  using every account.
- **November 2026 looked like a real month.** Rows loaded after the extract give it a 1AB of 48. The new
  `is_month_complete` flag marks a month complete only if it ended before statuses stop being known
  (`as_of`, never later than the extract): September and October are complete, November isn't.
- **A warning limit came from a guess.** The first build failed because I set the awaiting-status limit
  to 289 instead of the actual 589. Fixed.
- **Two of my own checks were wrong, not the model.** A recount compared `status = 'Occurred'`, which is
  null for an empty status and showed 821 false differences; a null-safe comparison shows 0. And
  DuckDB's `arg_max` skips null values, so a latest-row check returned the latest non-empty status
  instead of the latest row. I confirmed the two `arg_max` calls in the models only take values that
  are never null, and that no appointment has two versions loaded at the same moment.
- **Correction to the earlier analysis:** 2,786 appointments are awaiting a status, not 3,030. The other
  244 have a status that out-of-order rows hid, which step 5 recovers. Section 2 is annotated.

**Commands**

```powershell
dbt build
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"           # as Finance saw it at close
dbt compile --select check_first_appointments_from_scratch      # then run the compiled file with duckdb
```

**Checks**

- **September 2026, every row in the files:** 1AC 394, new-client 1AC 374, 1AB 587, and 43 assessments
  on counted accounts still awaiting a status. Of the month's 716 assessments, 394 count, 300 weren't
  completed, 18 are deleted appointments, 3 are on test accounts and 1 is on a deleted account.
- **September 2026 at Finance's close:** 1AC 376, new-client 1AC 356, 1AB 589, with 63 awaiting a
  status. Data loaded through Oct 3, 11:44 UTC.
- **Independent recount:** the from-scratch analysis matches the monthly mart in every month, with 0
  differences: 43 months by default and 42 at Finance's close.
- **Flags recomputed separately:** earlier visit, first assessment, new client and both count flags
  show 0 differences across all 12,243 assessments, and every person with a completed assessment has
  exactly one first.
- **Boundary records:** 900089266 (Aug 31, 10 pm New York) counts in August, and 900091027 (Sept 30,
  8 pm New York, Oct 1 in UTC) in September.
- **Point in time:** at the close, no account deleted after the close is treated as deleted.
- **Machine independence:** the four marts are identical row for row under UTC, Los Angeles and Tokyo
  sessions. In the Tokyo session a plain date cast puts 900091027's start on Oct 1, so the check would
  catch a missed conversion.
- **Tests can fail:** on a copy of the database I broke each new rule once (an excluded account without
  a reason, a No-Show marked completed, a non-completed assessment counted, a completed one not counted
  as booked, more new clients than 1AC, a missing assessment, an extra one). Each test failed; the
  untouched copy passes.
- **`dbt build`:** 122 pass, 14 warn (the 13 from earlier steps and the awaiting-status warning), 0
  errors, both by default and at Finance's close (553 awaiting there). The baselines still give 369 and
  234.
- **Docs:** `dbt docs generate` succeeds, and every column of every mart is documented, in table order.

## 12. Build step 7: choose the definition (done)

**What I built**

- `rpt_definition_options` in `models/reports/` (21 rows): the report month's number under each option
  of 8 open choices. Each row changes one choice from the recommended definition, and shows the
  difference from the recommended number.
- `returning_client_first_appointments` in `first_appointments_monthly`, so 1AC splits into new and
  returning clients.
- [docs/definition.md](docs/definition.md): the definition, and for each choice its options with their
  September numbers, my reasons, where it lives in the code and how to reverse it.

**The definition**

- **1AC, the headline number:** distinct people with a completed initial assessment (type 101 or 102,
  status Occurred, not deleted) that started in the month in New York time, on accounts that aren't
  test, internal or deleted. Split into new clients (type 101, no earlier completed visit on any of the
  person's accounts) and returning clients.
- **1AB alongside:** the same people rules, on the booking date, whatever the assessment's status.
- **Timing:** preliminary at Finance's close, final at the next month's close.
- **September 2026:** 394 final (374 new, 20 returning), 376 at Finance's close. 1AB is 587 (589 at
  the close).

**What the data showed**

- **A month keeps rising for about a month after its close.** I rebuilt the project at eight cut-offs,
  assuming each close runs on the 3rd at 12:00 UTC as September's did. July rose from 369 at its close
  to 384 at the next, August from 335 to 362, and September from 376 to 394. Afterwards they moved by 2
  at most. That's why the definition is preliminary at close and final a month later.
- **Counting accounts or people gives the same September total**, but not the same split: looking up
  earlier visits per account would call 378 clients new instead of 374.
- **The deleted September assessments marked Occurred aren't same-time duplicates.** 15 of the 18 belong
  to people with another completed assessment on the same account, 8 to 23 days apart, so counting
  deleted appointments would add only 3 people.
- **First-visit counting, Marketing's idea, equals 1AC minus the people seen before** in September (376
  against 394). Everyone whose first-ever visit was in September had an assessment as that visit.

**Tests**

- One row per choice and option, with nothing empty and the metric limited to 1AC or 1AB.
- `assert_definition_options_match_monthly_mart`: every choice has exactly one recommended option, the
  recommended option gives the monthly mart's 1AC, the 1AB option gives the mart's 1AB, and the report
  month exists in the mart.

**Loopholes closed while building**

- **A choice with no recommended option could have vanished from the report.** Taking the difference
  through a join would have dropped its rows silently. The difference uses a window instead, so it
  becomes empty and fails its not-null test, and the singular test checks for exactly one.
- **The match test could have passed on an empty month.** If `report_month` were outside the mart, the
  comparisons would have nothing to compare. The test now reports a missing month as a failure.
- **Merging the uncertain pairs per account would have split people.** Someone with two accounts, one of
  them in a pending pair, would have ended up with two person ids. The merge works at the person level.

**Commands**

```powershell
dbt build
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"   # at Finance's close
dbt build --vars "{as_of: '2026-11-03 12:00:00+00'}"   # at the November close: September's final number
```

**Checks**

- **Independent numbers:** before writing the model, I computed the recommended number and 12 of the 13
  alternatives with separate SQL, and afterwards the 13th (keeping test and internal accounts, 396).
  Every one matches the report.
- **Both views:** the recommended options give the mart's 1AC by default (394) and at Finance's close
  (376), and the test passes in both.
- **Tests can fail:** on a copy of the database I removed a choice's recommended option, added a second
  one, changed a recommended number, changed the mart's 1AB, deleted the report month from the mart and
  duplicated an option. Each was caught; the untouched copy passes.
- **Machine independence:** the four marts and the report are identical under UTC, Los Angeles and
  Tokyo sessions.
- **`dbt build`:** 135 pass, 14 warn (the known problems from earlier steps), 0 errors, by default and
  at Finance's close. The baselines still give 369 and 234.
- **Docs:** every column of every model is documented, in table order.

## 13. Build step 8: reconcile 369 and 234 (done)

**What I built**

Four models in `models/reports/reconciliation/`:

- `rpt_reconciliation_steps` (18 rows): each step of both bridges, with its category (starting point,
  fix, definition or timing), what it counts (contacts, accounts or people) and why it's needed.
- `rpt_reconciliation_populations` (6,535 rows): who is counted after each step, with the person behind
  each member.
- `rpt_reconciliation_changes` (230 rows): every person a step adds or removes, with the contacts,
  accounts or person counted for them before and after.
- `rpt_reconciliation` (18 rows): the two bridges, with the count after each step, the change, and how
  many it added and removed.

Also:

- Two variables in `dbt_project.yml`, taken from the queries rather than settings to change:
  `queries_month` (2026-09-01) and `finance_close_at` (2026-10-03 12:00 UTC).
- [docs/reconciliation.md](docs/reconciliation.md): both bridges, with what each step moved and why.

**The bridges**

| Finance | Change | Count | Marketing | Change | Count |
|---|---|---|---|---|---|
| 0. Finance's query | | 369 | 0. Marketing's query | | 234 |
| 1. Months in New York time | +8 −1 | 376 | 1. Both CRM exports read correctly | +109 | 343 |
| 2. Statuses hidden by out-of-order rows | +2 | 378 | 2. Statuses hidden by out-of-order rows | +1 | 344 |
| 3. Test and internal accounts left out | −2 | 376 | 3. Deleted appointments aren't visits | +26 −3 | 367 |
| 4. People, not accounts | 0 | 376 | 4. Test and internal accounts left out | 0 | 367 |
| 5. Deleted accounts left out | 0 | 376 | 5. People, not contacts | −8 | 359 |
| 6. Visits documented after the close | +22 −3 | 395 | 6. First visit on any of the person's accounts | +1 −4 | 356 |
| 7. Accounts deleted after the close | −1 | 394 | 7. Deleted accounts left out | −1 | 355 |
| | | | 8. No CRM contact needed | +21 | 376 |
| | | | 9. Initial assessments in the month, not first visits | +18 | 394 |

Bug fixes move Finance by +7 and Marketing by +133. Definition choices move Finance by 0 and Marketing by
+27. What changed after Finance's close adds 18 to Finance.

**What the data showed**

- **The renamed CRM column is the largest single cause:** 109 contacts. 58 were linked to their EHR
  account after the Sept 14 full export, and 51 were created after it.
- **Finance's query is close.** Its bugs move it by 7, to 376, which is the definition applied at its
  close. The other 18 are 19 more people whose visits were documented late (17 with no status at the
  close and 5 No-Shows, now Occurred, less 3 changed to Cancelled), and 1 account deleted since.
- **The hidden statuses are booking rows that loaded 68 and 35 minutes after the Occurred status**
  (appointments 900091013 and 900091492).
- **Marketing's step 6 works both ways.** 4 people first seen months earlier on another account drop
  out. 1 person whose contact is on an older account with no visits is added.
- **The 20 returning clients reconcile.** Marketing's last step adds 18 people with an earlier visit.
  The other 2 are type 102 assessments with no earlier visit on record, already counted at step 8.
- **Steps that change nothing are kept.** Finance's people and deleted-account steps, and Marketing's
  internal-account step, show that those rule differences don't matter for September.

**Tests**

- Each model's grain is unique, keys are never empty, and bridge, category and unit take only their
  allowed values.
- Every counted member belongs to a step that `rpt_reconciliation_steps` defines, and every row of
  `rpt_reconciliation_changes` records a real change.
- `assert_reconciliation_bridges_hold` fails if:
  - either bridge doesn't start from exactly the accounts or contacts its original query counts,
    compared one by one;
  - steps don't run 0, 1, 2… without gaps, a step counts nobody, or a step counts something other than
    its unit;
  - a step's count isn't the previous count plus the people it added, minus those it removed;
  - the bridges end at different numbers, or not at the monthly mart's 1AC (with `as_of` unset);
  - with `as_of` at Finance's close, Finance's last step before the timing steps isn't that build's 1AC.

**Loopholes closed while building**

- **Jinja trimming broke the SQL.** `{%- set ... -%}` swallowed the line break after the header comment,
  so the first line of SQL became part of the comment and the model failed to parse. Plain tags fixed
  it.
- **A check that couldn't fail.** Comparing each count with the previous count plus `change` always
  holds, since `change` is computed from the counts. The test uses the added and removed people from
  `rpt_reconciliation_changes` instead.
- **A person could have been counted twice at a people step.** Someone reaching a step through two
  accounts or contacts would have had two rows there, breaking the model's grain. Each population now
  carries its person, and people steps select distinct people.
- **A step that counted nobody would have vanished.** The step names came from the member rows. The
  steps now live in their own model, the bridge shows 0 for an empty step, and the test fails on it.
- **The bridges could have drifted with `as_of`.** They explain fixed numbers from fixed moments, so
  they use only inputs that don't depend on `as_of`, and the test compares them with the mart only when
  `as_of` is unset or at Finance's close.
- **128-bit integers.** DuckDB sums whole numbers into 128-bit integers, which other tools handle
  badly. Added and removed are cast to regular 64-bit integers.

**Commands**

```powershell
dbt build
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"   # the bridges don't change; Finance's step 5 matches the close
duckdb one_trusted_number.duckdb -c "select * from rpt_reconciliation order by bridge, step_order"
```

**Checks**

- **Starting points:** both re-implemented queries count exactly the original queries' accounts and
  contacts, with none extra and none missing.
- **Every step adds up:** each step's change equals the sum of its per-person changes. The 230 change
  rows net to +185, which is (394 − 369) + (394 − 234).
- **The facts behind each step:** checked against the appointment history and both CRM exports. That
  covers the Sept 30 evening assessments, the late booking rows, the statuses changed after the close,
  and the CRM status of the 21 people with no contact.
- **Both views:** with `as_of` unset, both bridges end at 394, the mart's 1AC. At Finance's close, the
  bridges are unchanged, and Finance's step 5 (376) equals the mart there.
- **Tests can fail:** on copies of the database I made 14 changes, one rule broken in each. I changed a
  starting member, dropped one, removed a step, emptied a step and rebuilt the bridge, and miscounted the
  people added. I moved one bridge's end and changed the mart's 1AC. I mislabelled the unit of three
  steps, put a member at an undefined step, duplicated a member, zeroed a change and changed the mart's
  1AC at the close. Each was caught; the untouched copies pass, by default and at the close. Only the
  new empty-step check catches an empty middle step, since the counts around it still add up.
- **Machine independence:** the four reconciliation models and the monthly mart are identical under
  UTC, Tokyo and Los Angeles sessions.
- **`dbt build`:** 169 pass, 14 warn (the known problems from earlier steps), 0 errors, by default and at
  Finance's close. The baselines still give 369 and 234.
- **Docs:** every column of every model is documented, in table order.
- **A DuckDB trap for ad-hoc queries:** a correlated `not exists` against the `int_clients__persons`
  view ran out of memory (12.5 GiB). DuckDB pushes the outer row into the view's recursive query, which
  then runs once per account. The same check as a join is instant. No model uses that pattern.

## 14. Build step 9: validate everything (done)

**What I built**

- **Unit tests** (dbt unit tests, in `models/intermediate/_int__unit_tests.yml` and
  `models/marts/_marts__unit_tests.yml`): small made-up inputs with known answers, one for each rule the
  numbers rest on. They run in `dbt build` before the model they test.
  - `history_late_arrivals_never_become_current`: a booking row loaded after the status, and a status
    row loaded after the deletion, are late arrivals and never current. A status corrected later, in
    load order, replaces the earlier one.
  - `current_state_at_finance_close_uses_only_what_had_loaded` and
    `current_state_with_every_row_shows_later_statuses`: the same five appointments read at Finance's
    close and with every row. At the close, a status loaded after it isn't known yet and an
    appointment first loaded after it isn't there. With every row, both count. Late rows never win in
    either.
  - `persons_match_on_name_birth_date_and_a_shared_contact`: name and birth date plus a shared phone or
    email, in any letter case, including through a third account. A name and birth date alone, or a
    different birth date, never match. Test accounts are never matched. The seed's decisions win.
  - `initial_assessments_count_and_new_client_rules`: who counts toward 1AC and 1AB, and who is a new
    client: type 101 with no completed visit of any type before it, on any of the person's accounts.
  - `monthly_counts_people_once_on_the_right_dates`: 1AC by start month and 1AB by booking month, a
    person with two accounts counted once, empty months shown, an unfinished month marked incomplete.
  - `clients_crm_contacts_and_deletions_as_of_close`: two CRM contacts on one account, a contact on
    another of the person's accounts, and an account deleted after the close still active at the close.
- **Edge cases for the macros:**
  - `assert_report_dates_use_new_york_time`: 15 timestamps, each checked for its instant, its New York
    date and its month. They cover the 8 pm month boundary (Sept 30 8 pm in New York is Oct 1 in UTC),
    a Pacific client at 9:30 pm on Aug 31 (Sept 1 in New York), both daylight-saving nights (including
    the hour that doesn't exist on Mar 8, and 1:30 am on Nov 1 written with either offset), New Year's
    Eve, a Dhaka-stamped time, and the UTC load and CRM times (with milliseconds).
  - `assert_phone_numbers_normalize`: 16 cases: every phone format seen in the EHR, extensions in any
    case, and numbers that must become null rather than a wrong number.
- **`rpt_monthly_comparison`** (43 rows): every month under the old and the new logic. Finance's query
  run at each month's close, Marketing's query, and the trusted number at the close, at the next
  month's close and with every row. A month's close is taken to be the 3rd of the next month at 12:00
  UTC, as for September. It reads only inputs that don't depend on `as_of`, so it's the same in every
  build.
- **`rpt_data_quality`** (41 rows): one row per known problem in the five files. It gives the records
  affected today, whether the problem can change a first-appointments number, how the models handle
  it, what to fix at the source, and the tests that watch it. The counts are live.
- **`validation/prove_tests_can_fail.py`**: breaks one thing on purpose for every custom test and checks
  the test catches it (see Checks). It works on copies under `validation/.run/`, which git ignores, and
  never touches the repo.
- **New tests:**
  - `assert_monthly_comparison_agrees_with_models`:
    - September's Finance and Marketing logic gives exactly the original queries' 369 and 234, its
      number at the close is Finance's bridge before the timing steps (376), and its latest number is
      where both bridges end (394);
    - the comparison's months are the mart's, and with `as_of` unset every month's latest number is the
      mart's 1AC;
    - in a build at any month's close, that month's number at the close and the previous month's at
      its next close are the mart's 1AC.
  - `assert_data_quality_report_covers_known_issue_tests`: every test that can warn instead of failing
    is named in `rpt_data_quality`, and every test it names exists. So every warning in a build has a
    row that explains it.
  - `rpt_monthly_comparison_known_issue_sharp_drops`: warns on June 2026 and fails on a new sharp drop.

**What the data showed**

- **Months keep rising after their close, then stop.** In the past year, each month rose 3–8% after its
  close (+8 to +27 people). In all 40 months that are final, the number moved by at most 4 after the
  next month's close. That supports making a month final at the next close.
- **Finance's logic is close in every month:** within −2 and +9 of the trusted number at the same close.
  September is −7: the statuses hidden by out-of-order rows, and the Sept 30 evening assessments.
- **Marketing's gap is new.** From January 2025 to August 2026, its logic stayed within 3 to 28 of the
  trusted number. It then fell 160 below in September and 367 below in October. The incremental CRM export, with its
  renamed link column, covers Sept 15 to Oct 31. Every client linked or created since then is lost, so
  the gap grows each month the export is read wrongly.
- **June 2026 is the only sharp drop** (296, after 418 in May). Only initial assessments fell. All
  appointments, completed visits and the weekly loads were normal, so it's a real dip in intake, not
  missing data.
- **41 known problems:** 20 can change a first-appointments number, and the rest matter for other uses
  of the data or for loading it. 16 tests watch them, and each of the 15 warnings in a build is a row of
  the report.

**Loopholes closed while building**

- **A close after the extract can't be rebuilt.** Nothing in the files happened after the extract: the
  rows loaded later are 2,415 new bookings and 19 late copies of earlier events. So the comparison's
  close-time numbers are null when the close came after the extract (October's, on Nov 3). Otherwise
  they'd show a number that looks real but misses every status set in between.
- **Marketing's logic uses Marketing's own email filter** ("clinic.internal" anywhere in the address),
  not the staging flag (the domain only), so the comparison runs the query as written.
- **A column-level expression test had the column name glued to its expression**
  (`is_sharp_drop not is_sharp_drop`), a syntax error. It's a model-level test now.
- **The coverage check first matched itself,** because its name contains "known_issue", and it missed a
  known-issue test named differently. It now selects tests by configuration: any test allowed to warn
  must be named in the report.
- **Builds at an early cut-off failed two tests.** With `as_of` before any record of September 2026, the
  mart rightly ends earlier, but the "report month missing" checks fired. They now fire only with
  `as_of` unset, or when the month falls inside the months the mart covers. Found by building at seven
  month-end closes.
- **The breaking script had a trap of its own.** DuckDB names a database's catalog after its file, and
  dbt writes that name into every view, so a copy under another file name broke every view that reads
  another model (20 tests errored in the first control run). The copy keeps the file name.
- **Line endings.** Git on Windows can check files out with CRLF line endings, so the script's text
  changes match either kind.
- **Stale results.** A dbt run that stops early leaves the previous run's results behind. The script
  deletes them before every run, so an old result can never count as a catch.

**Commands**

```powershell
dbt build
.venv\Scripts\python validation\prove_tests_can_fail.py      # macOS/Linux: .venv/bin/python validation/prove_tests_can_fail.py
duckdb one_trusted_number.duckdb -c "select * from rpt_monthly_comparison order by month"
duckdb one_trusted_number.duckdb -c "select * from rpt_data_quality order by issue_order"
```

**Checks**

- **Tests can fail:** the script made 68 breaks, and all 68 were caught.
  - Every custom test has at least one break: all 66, which are 15 singular tests, 44 dbt_utils tests
    and tests with warning thresholds, and 7 unit tests. A coverage check fails if a new one is added
    without a break.
  - Data tests were broken by changing rows on a copy of the database: one more record for each known
    issue, a duplicate or missing row, a value that breaks a rule.
  - The rules themselves were broken in a copy of the project:
    - taking the latest row as the current state, as both original queries do;
    - using rows loaded after the cut-off;
    - no longer recognising late arrivals;
    - matching test accounts into people;
    - ignoring earlier visits for new clients;
    - counting assessments instead of people;
    - treating later deletions as known at the close;
    - casting dates in the session's timezone;
    - setting the reporting timezone to UTC;
    - keeping capitalised extensions in phone numbers.
  - On an unchanged copy, 51 of these tests pass and 15 warn for known issues.
- **Edge cases:**

  | Edge case | Covered by |
  |---|---|
  | Daylight-saving nights, the 8 pm month boundary | `assert_report_dates_use_new_york_time` |
  | Appointments deleted, then a late status | the history and current-state unit tests |
  | A genuine restore, a status set after the deletion | `assert_appointment_late_arrivals_are_old_snapshots`, shown to catch one |
  | Statuses changed after the close | both current-state unit tests |
  | Clients with two CRM contacts | `clients_crm_contacts_and_deletions_as_of_close` |
- **Every month, two ways:**
  - With every row, the comparison's latest number equals the mart's 1AC in all 43 months.
  - I built the project at seven month-end closes: Jan 2024, Mar 2025, and Mar, Jun, Jul, Aug and Sept
    2026. In each build, the month's number at the close and the previous month's number at its next
    close equal that build's 1AC. That's 14 pairs, all equal.
- **Independent recount:** I ran the from-scratch check, which uses plain SQL on the raw files and none
  of the models, for every month instead of one. It found 0 differences from the mart in 1AC,
  new-client 1AC and 1AB: in 43 months with every row, and in 42 months at Finance's close.
- **Builds:** every build ran with 0 errors.
  - From an empty database: 205 pass, 15 warn. The same at Finance's close, at the August close and at
    a mid-month cut-off (Sept 15).
  - At the five earlier closes: no errors either. The 2024 and 2025 builds warn less (12 and 14),
    because some known problems didn't exist yet.
- **`as_of` checks:** a malformed `as_of` still stops dbt with a clear message (a date with no time, a
  time with no offset, free text). The same moment written as 2026-10-03T08:00:00-04:00 is accepted.
- **Machine independence:** all 14 tables come out identical, row for row, from builds with UTC, Tokyo
  and Los Angeles sessions.
- **Docs:** every column of the 22 models and the seed is documented, in table order (313 columns). The
  five sources match their file headers, in order.
- **`dbt build`:** 205 pass, 15 warn (the known problems, all explained in `rpt_data_quality`), 0
  errors. The baselines still give 369 and 234, and the trusted 1AC is 394.

## 15. Build step 10: write-ups (done)

**What I built**

- **[README.md](README.md):** a new front page above the brief, which stays unchanged below a rule. It
  covers:
  - the answer: September's key numbers in one table
  - where each deliverable is
  - how to run the project, see the results, rebuild it at a moment, run the original queries and prove
    the tests
  - the definition, and why it serves both teams
  - the reconciliation in one table, with its main causes
  - the decisions and assumptions, each with the evidence behind it
  - how the project is built, and how it's tested
  - the known data problems that can change the number
  - how each feed would load incrementally in production
  - what I'd do next
- **[docs/note_to_finance_lead.md](docs/note_to_finance_lead.md):** the half-page note. A five-row table
  takes Finance's 369 to 394. Then come the three bugs, what changed after the close, Marketing's 234 in
  two sentences, and three recommendations. It mentions no ids or names.
- **`assert_write_ups_quote_the_models`:** a test that reads the four write-ups and checks every table of
  numbers in them against the models.
  - In the default build it checks 89 table rows: 32 in the README, 5 in the note, 23 in the
    reconciliation and 29 in the definition.
  - In a build at Finance's close it checks the 26 numbers in the At close columns of
    docs/definition.md.
  - A row is found by its labels and checked by its numbers, which may be bold or followed by words
    ("376 people"). A cell the build can't know, such as September's number at the November close in
    the default build, is skipped.
  - Numbers in sentences aren't covered. I checked those by hand against the models.
- **Three new breaks** in `validation/prove_tests_can_fail.py`, one for each way a write-up can go stale:
  - a number changed in the README;
  - a number changed in the model but not in the documents;
  - a number changed in an At close column of docs/definition.md, in a copy rebuilt at the close.

**Loopholes closed while building**

- **The documented `as_of` command failed in PowerShell.** Windows PowerShell 5.1 drops the inner double
  quotes of `--vars '{as_of: "…"}'`, so dbt received invalid YAML. I had only run it in Git Bash, where
  it works. Every copy now uses `--vars "{as_of: '…'}"`, which works in PowerShell, cmd and bash: in
  `dbt_project.yml`, `docs/definition.md` and the commands in this file.
- **The write-ups could go stale without anyone noticing.** "Numbers come from the model" was a
  promise, not a check. Now a change in the data or the logic that moves a quoted number fails the
  build until the document is updated.
- **A missing number can't pass silently.** If a model has no value for a number a document quotes,
  for example because the month isn't built, that row fails instead of being skipped.

**Commands**

```powershell
dbt build
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"     # also checks the At close columns of docs/definition.md
.venv\Scripts\python validation\prove_tests_can_fail.py
```

**Checks**

- **`dbt build`:** 206 pass, 15 warn (the known problems), 0 errors, both by default and at Finance's
  close. The new test passed in both, checking 89 rows and 26 rows.
- **Tests can fail:** the script made 71 breaks, and all 71 were caught, including the three new ones.
  The coverage check found 67 custom tests (16 singular tests, 44 dbt_utils tests and tests with warning
  thresholds, and 7 unit tests), none without a break. On an unchanged copy, 52 of these tests pass and
  15 warn for known issues.
- **Every number in a sentence** was checked against the models. For example: the 2,026 archive dates
  and 27 CRM updates stamped at the extract moment, the 19 late rows that record a status or a deletion
  from before it, 42,856 accounts making 42,248 people, and the rise of 3–8% after each close over the
  past year.
- **The brief is unchanged:** the end of the README matches the original in git, byte for byte.
- **Links:** all 30 relative links in the README, the docs, my_approach.md and this file lead to a file,
  and every #anchor matches a heading.
- **Half a page:** the note is 264 words and a five-row table. The first draft ran to 310 words.
- **Privacy:** no mart or report has a column holding a name, birth date, email or phone number, as the
  README says.

## 16. Build step 11: run from a fresh clone (done)

**What I did**

I cloned `main` from GitHub into an empty folder outside OneDrive and followed the README word for word
in a new PowerShell window. Nothing came from the working folder: no Python environment, no database,
no dbt packages. Then I ran every other command the README lists.

| README command | Result in the clone |
|---|---|
| `python -m venv .venv`, then activate | Created on Python 3.14, the version a plain `python` gives on this machine. The working folder uses 3.12 |
| `pip install -r requirements.txt` | Every pinned version installed: dbt-core 1.12.8, dbt-duckdb 1.12.0, and DuckDB and its command-line tool 1.5.6 |
| `dbt deps` | dbt_utils 1.4.2, as locked |
| `dbt build` | 206 pass, 15 warn, 0 errors, starting from no database |
| The README's two result queries | September: 394, with 374 new and 20 returning, 587 booked and 43 awaiting a status. Both bridges end at 394 |
| `duckdb -f` on both original queries | 369 and 234 |
| `dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"`, then `dbt build` | 0 errors both times: 376 at the close (356 new, 589 booked, 63 awaiting a status), then 394 again |
| `python validation/prove_tests_can_fail.py` | 71 of 71 breaks caught, and all 67 custom tests have a break. On an unchanged copy, 52 pass and 15 warn |
| `dbt docs generate`, then `dbt docs serve` | The site built and served its page, catalog and manifest. I stopped the server after checking |
| The from-scratch recount, as its header says | 394, 374 and 587, the same as the monthly table |

**Loopholes closed while building**

- **A wide result could hide the numbers.** The README's first query returns 12 columns. In a terminal
  of normal width, DuckDB hides the middle columns to fit, and those can include the counts. The query
  now uses `-line`, one column per line. I ran it in the clone in PowerShell and in Git Bash.
- **The README named only the Python version I built with.** A plain `python` here is 3.14, not 3.12.
  Everything installed and built on 3.14 with identical results, so the README now says it has run on
  both.
- **The break script couldn't run twice in a deep folder.** Its copy of the project sits 24 characters
  deeper than the repo, so once the repo's own path passes 74 characters, some files dbt writes in the
  copy have full paths of 260 characters or more. On a standard Windows setup Python's usual delete
  can't remove those, so the next run stopped at its first step, clearing the old copy, with
  WinError 3. The script now deletes through Windows' extended-length paths, which have no such limit,
  in local and network folders, and it removes its copy of the project when it ends. `results.json`
  and the copy of the database stay.
- **A deep clone couldn't be deleted the usual way.** dbt writes some files 160 characters deep in the
  repo, so once the repo's own path passes 98 characters, their full paths reach 260. The build still
  works, but PowerShell can't delete the folder. The README now says, before the commands, to clone
  into a folder whose path is under about 90 characters.

**Commands**

```powershell
git clone https://github.com/Chinmay1220/One-Trusted-Number.git
cd One-Trusted-Number
# then every command in the README, in order
```

**Checks**

- **Same results:** all 14 tables in the clone's database are identical, row for row, to those in the
  working database, from 4 rows to 93,961. The two were built on different Python versions.
- **Nothing leaks into git:** after all the runs, `git status` in the clone is clean. Everything the runs created
  is ignored by `.gitignore`: the environment, dbt's packages, logs and output, the database and the
  break script's copies. `dbt deps` left `package-lock.yml` unchanged.
- **Windows line endings:** the clone checked out all 74 tracked files with CRLF line endings, as a
  Windows reviewer gets them, and every build, test and break passed that way.
- **Bash:** in Git Bash, the `--vars` quoting compiles with the moment set, the brief's
  `duckdb < file` gives 369 and 234, and both result queries work.
- **Scripts blocked:** in a PowerShell started with scripts disabled, as on a new Windows install,
  activation fails with Windows' usual error. The README's one-line fix lets it activate, and only in
  that window.
- **After the step 11 commit was pushed:** a second fresh clone of it gave the same results: every
  pinned version installed, 206 pass, 15 warn and 0 errors, 394, 374 and 587, and a clean `git status`.
- **The break script in deep folders:**
  - in a clone at a 96-character path, the script as first committed caught its break but left 2 files
    of 260 characters or more behind, the longest 281, and its second run stopped with WinError 3;
  - in a clone at a 98-character path, after the first version had left the same kind of leftover (the
    longest file 283 characters), the fixed script ran twice. Each run caught its break, left no copy
    of the project and kept `results.json`. No path in the clone then reached 260 characters, and
    PowerShell deleted the whole clone;
  - on a local folder and a network folder with files whose full paths are 380 and 394 characters,
    Python's usual delete failed and the script's delete removed everything. My first version of the
    fix failed on the network folder (WinError 123, an invalid name), so network paths now get their
    own extended form.
- **A deeper folder:** in a clone at a 108-character path, `dbt build` gave 206 pass, 15 warn and 0
  errors with 17 files at 260 characters or more, and PowerShell couldn't delete the folder.
- **The fix, in the working folder:** `dbt build` gave 206 pass, 15 warn and 0 errors, and the full
  break script caught 71 of 71 with a clean control run and coverage check, then removed its copy of
  the project.
- **From a fresh clone again:** I cloned `main` from GitHub into a 98-character path, copied in the
  changed README and break script, and followed the README on Python 3.14. Every pinned version
  installed and `dbt build` gave 206 pass, 15 warn and 0 errors. The full break script gave 52 pass and
  15 warn on the unchanged copy, found a break for all 67 custom tests and caught 71 of 71. A second
  run worked and left no copy behind. `git status` showed only the two changed files, and PowerShell
  deleted the clone.
- **Not tested:** macOS and Linux. The commands there differ only in how the environment is activated,
  which the README gives.

## 17. Questions from review (done)

After step 11 I went back through the results question by question. I checked every answer against the
data and wrote down what the docs didn't already say.

**Questions answered**

| Question | Answer | Written down in |
|---|---|---|
| What are the +7 between Finance's 369 and the 376 at its close? | Three bugs: months cut in UTC (8 in, 1 out), rows loaded out of order (+2) and test accounts (−2) | docs/reconciliation.md, Finance steps 1–3, now with an out-of-order example |
| Why does Finance's query stop at an October date? | It's when Finance pulled the data, not the month it counts. Results are recorded late: 16 of the 369 arrived between Oct 1 and the close | docs/reconciliation.md, Finance step 6 |
| Why add changes made after that date? | They're September visits whose results were entered late. Without its cut-off, Finance's own query gives 387 | docs/reconciliation.md, Finance step 6 |
| What does the +23 for deleted appointments in Marketing's bridge mean? | Marketing's query takes each client's earliest "Occurred" visit without checking deletion. Leaving deleted ones out adds 26 contacts and removes 3 | docs/reconciliation.md, Marketing step 3 |
| Did a deleted "Occurred" appointment take place, for example account 98150814's on July 29? | The data can't say: the status says yes, the deletion withdraws it, and the EHR doesn't record why. The evidence points to entry mistakes | docs/definition.md, choice 7 |
| Why count someone who had a visit before September? | If the earlier visit was deleted, they count as new; if it was real, as returning, because the glossary counts any initial assessment | docs/definition.md, choices 3 and 7 |
| Which decisions did I make, and what were the other options? | 21: 3 on the approach, 8 on reading the data, 9 on what to count and 1 on the order of the bridge | my_approach.md, README.md under "Decisions and assumptions", docs/definition.md |

**What the data showed**

- **Type 101 isn't labelled "first-time client".** The types file names 101 "Initial Assessment" and 102
  "Initial Assessment - Returning Client". The README, the definition, this file, the model descriptions
  and the name of a data-quality issue had called 101 "first-time client"; they now use the file's names.
- **Counting deleted appointments would change who is new.** Rebuilt with the model's own new-client
  rule, that option gives 397 people: 353 new and 44 returning, against 374 and 20. 24 new clients had a
  deleted "Occurred" assessment in July or August and would become returning. A quicker count, the 39 new
  clients with any earlier deleted "Occurred" assessment, overstates it: for 15 of them the deleted
  assessment falls in September itself and would become the one they're counted on.
- **Returning clients mostly came back after a break.** 18 of September's 20 had a real completed visit
  before: last seen within a month for 3, one to six months earlier for 11 and over six months earlier
  for 4.
- **Appointment IDs aren't in booking order.** Account 98150814's two assessments have consecutive IDs but
  were booked a month apart, the lower ID later. IDs come in blocks per client.

**Checks**

- `dbt build`: 206 pass, 15 warn, 0 errors. The write-ups test confirms that the renamed data-quality row
  in the README matches the model.
- Every number added to the docs was computed again from the models or the raw files for this section.
- All 31 relative links resolve, including the new one to choice 7 in docs/definition.md.

**Later questions**

I then walked through the finished project question by question. The answers are written down in
[my_approach.md](my_approach.md): the other approaches and their trade-offs in section 3, and everything
else in [section 6](my_approach.md#6-explaining-the-solution).

| Question | Where in my_approach.md |
|---|---|
| How do I explain the approach from the start, in plain English? | 6.1 |
| What other approaches were there, and what does mine cost? | Section 3 |
| Why do 369 and 234 keep coming up, and what is a baseline model? | 6.3, 6.4 |
| What happens if we only correct Marketing's query? | 6.5 |
| What does dbt do here? | 6.6 |
| How is the project laid out, and what does the database hold? | 6.7, 6.8 |
| Which decisions did I make, and why? | 6.9 |
| How will Finance and Marketing get the numbers? | 6.10 |
| What happens at the next load, or when a file gains a column? | 6.11 |
| Why keep many rows per appointment instead of one? | 6.12 |
| Does EHR data need permissions, and what should Marketing see? | 6.13 |

Two findings from these questions aren't fixed yet:

- dbt saves the failing rows of every test, and 5 of those saved tables hold 2,421 rows with names,
  birth dates, emails or phones.
- Appointments staging removes exact copies by comparing every column, so a new column that differs
  between copies would keep them, and the uniqueness test would stop the build.

Rechecking the numbers while writing them down corrected three claims from my answers:

- **The rise after close.** "Months rose 4–8% after their close" is true only for July to September
  2026. Over the past year the rise was 3–8% (December 2025 rose 3.1%), as the note to the finance
  lead says. One sentence in docs/definition.md said "every month by 4–8%" and now says 3–8% over the
  past year.
- **Accounts with no CRM contact.** Not all 2,429 real accounts with no CRM contact had a visit: 458
  had a completed one. The reason not to require a contact is the 21 people with a completed September
  assessment who would be left out (394 becomes 373).
- **Out-of-order rows.** Of the 247 appointments whose last row to arrive is older news, 244 have a late
  booking row hiding a status: 161 Cancelled, 53 Re-Scheduled, 21 Late Cancellation, 8 Occurred and 1
  No-Show. The other 3 would have their deletion undone. Only 8 are completed visits turned back into
  bookings.

Every number in these answers was checked against the models. Only my_approach.md, one sentence of
docs/definition.md and this file changed; no model or test changed.

**Plain-English version**

[my_approach_in_plain_english.md](my_approach_in_plain_english.md) now tells the whole story in plain
English: where it started, the three causes of the gap, how the project was built and checked, the
other approaches, why dbt, what it costs, and the numbers worth quoting exactly. The README and
my_approach.md link to it. Every number in it was checked against the models; no model or test
changed.

## 18. Final review and full check (done)

I answered a last round of questions and checked the whole project again from scratch. The answers,
the results and notes for presenting are in [presentation_notes.md](presentation_notes.md).

**Questions answered**

- Is the project built only for this problem? (section 1)
- What happens when more files arrive: extra columns, other names, other formats, and should old files
  be kept? (section 2)
- Is it automated? (section 3)
- How are empty values read, and what do the checks cover? (section 4)
- Does it run on Mac and Linux? (section 5)
- How should it be shown on GitHub? (section 7)
- What does the brief ask for, and what are the interviewers likely to look for? (section 8)

**Checks**

- A fresh clone from GitHub, run by following the README, on Windows with Python 3.14 and in a Linux
  container with Python 3.12: 206 pass, 15 warnings, 0 errors, and 394 (374 new, 20 returning). Built
  at Finance's close: 376.
- The test-break script caught 71 of 71 breaks in both.
- On throwaway copies: an extra column in every file changed nothing; an extra column that differs on
  every appointment row stops the build; a renamed column stops the build; the types file read as JSON
  gave the same result.
- The data files and the two queries are unchanged since they were delivered.
- Every number added to the notes was checked against the models or the raw files.

**Found, not fixed yet**

- The brief's fifth deliverable asks the README to say how AI tools were used. The README doesn't yet,
  and that line was removed from the README's copy of the brief.
- The note to the finance lead and docs/definition.md call 394 final, but September becomes final only
  at the Nov 3 close.
- First and last names have no not-null tests, though person matching uses them.
- The README's first command needs a Mac/Linux version, `python3 -m venv .venv`.
- The small wording points listed in section 6 of the notes.
- The two findings from section 17 are still open.

Only presentation_notes.md, my_approach.md and this file changed; no model, test or other document
changed.

## 19. Snapshots and keeping every delivery (done)

Asked for: keep every delivered file exactly as it arrived, in dated folders, move processed files to an
archive instead of deleting them, and add dbt snapshots.

**What I built**

- `snapshots/snp_ehr_clients.sql` and `snapshots/snp_ehr_appointment_types.sql`: snapshots of the two
  files that arrive as full copies, so the values a new delivery overwrites are kept. They record the
  raw file, compare every column (check strategy), and give a record dropped from a delivery a final
  version marked deleted (`hard_deletes: new_record`).
- `snapshots/snp_first_appointments_monthly.sql`: each month's numbers whenever a build changes them,
  comparing the counts and `is_month_complete`.
- `snapshots/_snapshots.yml`: descriptions and 9 tests: one current version per record, versions that
  end after they start, and unique version ids.
- `tests/assert_snapshots_match_the_latest_delivery.sql`: after a build, each snapshot's current
  versions are exactly the latest data. It returns keys only.
- `macros/snapshots.sql`: the snapshot time, the comparison the test and the guard share, the guard, and
  the monthly snapshot's compared columns.
- `dbt_project.yml`: `snapshot-paths`, and the `main_snapshots` schema.
- `validation/prove_tests_can_fail.py`: 11 new breaks covering the new tests.
- Keeping every delivery is written up in the README's production section, in presentation_notes.md
  section 9 and in my_approach.md 6.14. The five files in `data/` stay where they are, because the
  brief's queries read them there.

**Decisions**

- **Snapshots only where history would otherwise be lost:** the clients and types files, which arrive
  as full copies, and the monthly numbers. The appointments file is already a log of every change, and
  the CRM exports are kept as delivered and combined.
- **The file snapshots are dated by `extract_at`.** dbt-duckdb's own snapshot time is the current time,
  cast to a timestamp without a timezone. A macro replaces it with the extract moment, so the same
  deliveries always give the same history and replaying the archive rebuilds it exactly.
- **The monthly snapshot is dated by the build (`recorded_at`).** I first dated it by the extract too,
  then saw that a change of definition, which changes the numbers with no new delivery, couldn't be
  recorded.
- **Gates.** Each file snapshot depends on its staging model (`-- depends_on`), so a failing staging
  check skips it. The monthly snapshot depends on both file snapshots. That second gate came from
  testing: in an out-of-order replay the file snapshots refused the old files, but the monthly snapshot
  still recorded numbers built from them.
- **The guard.** A file snapshot refuses a changed delivery whose `extract_at` isn't later than its
  latest version, so changes are never dated at the wrong delivery.
- **What-if builds.** A build with `as_of` records nothing in the monthly snapshot.
- **Privacy.** The clients snapshot holds personal data. Its one test that would keep failing rows with
  personal details doesn't keep them, and the matching check returns keys only.

**Tried on a copy of the project first**

- First delivery on a new database: 42,856 account versions, 8 type versions and 43 months, every file
  version dated 2026-11-01 06:00 UTC. A rebuild with the same files added nothing.
- A simulated second delivery, `extract_at` one hour later: one account's timezone changed, one account
  dropped, one added, one type renamed and one September assessment completed. Exactly those changes
  were recorded, dated by the new extract, and September moved from 394 to 395.
- A build with `as_of` at Finance's close: the model showed 376, and nothing was recorded.
- Changed files under the old `extract_at`: the clients snapshot stopped with the guard's message, and
  nothing was recorded.
- The first delivery replayed after the second: both file snapshots stopped, and the monthly snapshot
  was skipped.
- A renamed column: staging failed and the snapshot was skipped.
- A new column: refused under the old `extract_at`; with a new one, every account got a new version
  once, which is dbt's rule for a new column.
- Both deliveries replayed on a new database: the file snapshots came out identical, row for row.

**Checks in the repo**

- `dbt build`: 219 pass, 15 warnings, 0 errors, 234 nodes in all (22 models, 3 snapshots, 201 data
  tests, 7 unit tests, 1 seed). September unchanged: 394 (374 new, 20 returning), 587 booked, 43
  awaiting a status.
- The test-break script: 82 of 82 breaks caught, 11 of them new. The control run passed (59 pass, 15
  known warnings), and all 71 custom tests have a break.
- `dbt docs generate` works and shows the 3 snapshots with their descriptions. A second build added no
  versions. Every link in the changed documents resolves.

Only the files listed above, the README, presentation_notes.md, my_approach.md,
my_approach_in_plain_english.md and this file changed; no existing model or test changed.

## 20. Ways to improve the project (done)

Asked which things beyond the deliverables would improve the project. The list is in section 10 of
[presentation_notes.md](presentation_notes.md), in six groups: the open gaps, running and reviewing it,
keeping the definition from drifting, stronger checks, production and privacy, and answers for the
business. Nothing in it is built yet.

**Checked before writing it**

- The repo has no GitHub Actions workflow, dev container, SQL style checker or Python lock file.
- `requirements.txt` pins 4 packages; installing them brings in 61 packages in all on Windows.
- No source has a freshness check, and no model has a contract, group, access setting, exposure or
  metric.
- The README's "What I'd do next" covers sign-off, the fixes at the source, the duplicate pairs,
  production loading and Marketing's report, so the list doesn't repeat them.
- The 43 September assessments with no status yet come from `first_appointments_monthly`.

Only presentation_notes.md, my_approach.md and this file changed; no model, test or other document
changed.

## 21. A structured copy in a new repo (done)

Asked for: the whole project in a new repo,
[One-Trusted-Number-Solution](https://github.com/Chinmay1220/One-Trusted-Number-Solution), laid out so
everything has one clear place, written in my own voice, built up step by step, with me as the only
author. I'll write the README's "How I used AI tools" section myself, so it's left empty.

**Layout**

- The dbt project stays at the top level, where dbt expects it.
- `data/` and `queries/` hold the brief's files byte for byte: the same git blobs as the brief's commit.
- Every write-up is in `docs/`: the brief word for word (`brief.md`), the definition, the
  reconciliation, the note to the finance lead, next steps, how it's built, the data issues and
  production loading.
- The README goes: a description with the answer, getting started (Windows and macOS/Linux commands),
  the results, what's in the repo, decisions and assumptions, the project structure, and "How I used AI
  tools" last.
- These notes (my_approach.md, my_approach_in_plain_english.md, steps.md and presentation_notes.md)
  stay in this repo only.

**Commits in the new repo**, each one checked with `dbt build` before it went in:

1. `4f67c4b` Setup, the raw files, the two queries and the brief: nothing to build yet; the queries
   give 369 and 234.
2. `bc143ef` Staging: 37 pass, 8 warnings, 0 errors.
3. `266a154` Intermediate and the seed: 86 pass, 13 warnings, 0 errors.
4. `2dbebd2` Marts: 124 pass, 14 warnings, 0 errors; September 394 (374 new, 20 returning).
5. `4114189` Reports and the recount: 205 pass, 15 warnings, 0 errors; both bridges end at 394, and the
   recount from the raw files agrees.
6. `1368a91` Snapshots: 218 pass, 15 warnings, 0 errors; a second build added no versions.
7. `4f7479e` The README and the docs.
8. `bc01859` The write-ups test and the break script: 219 pass, 15 warnings, 0 errors, the same as here;
   82 of 82 breaks caught, and all 71 custom tests can fail.

**Changes beyond the layout**

- Separate setup commands for Windows and for macOS/Linux, with notes for Ubuntu/Debian and for older
  Mac Pythons.
- The brief kept word for word in `docs/brief.md`, with all five deliverables.
- 394 is called the latest number, final at the Nov 3 close, in the note and in definition.md. The
  note's last row is now "Trusted number, latest".
- The note spells out the 18 after the close: 19 more people's visits documented, less 1 deleted
  account.
- The comment in int_appointments__history.sql now says a late booking row hides the status in 244
  appointments; 246 have one, but in 2 another row loads after it (rechecked).
- The reconciliation's "16" now says it takes Oct 1 in UTC; from midnight in New York it's 15
  (rechecked, and Finance's query without its cut-off still gives 387).
- definition.md says "the brief" where it used to say "the README".
- The write-ups test reads the data-issues table from `docs/data_issues.md`. A stale number there makes
  it fail (tried).

**Checks**

- No model logic changed, so every number is the same as here.
- Every link resolves, and the new text has no AI-sounding words or em dashes.
- A fresh clone from GitHub, set up by following its README: on Windows with Python 3.14, and in an
  Ubuntu 24.04 container with Python 3.12. Both gave 219 pass, 15 warnings, 0 errors, September 394
  (374 new, 20 returning), and 369 and 234 from the original queries. In the container, `python` didn't
  exist and `python3 -m venv` failed until `python3-venv` was installed, just as the README warns.
- Every commit is mine alone, with no other credit.

Only steps.md and my_approach.md changed here.

## 22. The README: incremental loading and how I used AI tools (done)

Asked for: the brief's fifth deliverable, a README covering how to run the project and the decisions,
"including how you used AI tools", shown as a draft first. The brief also wants the incremental-loading
explanation in the README itself, and the new repo's README only linked to `docs/production.md`.

**What changed in the new repo's README** (commit `d0c7691`):

- A new section, "Loading the feeds incrementally in production", after the decisions. It goes feed by
  feed:
  - appointments load incrementally: rows by `_loaded_at` with a short lookback, a row hash as the
    `unique_key`, the history rebuilt with `delete+insert` on `appointment_id`, and the current state
    merged on `appointment_id`
  - CRM contacts are mapped to one set of columns in staging and merged on `id`
  - clients and appointment types use the snapshots already built
  - people and the monthly numbers still rebuild in full
  - it also covers `on_schema_change='fail'`, `--full-refresh`, the scheduled build and freshness
    checks
  - `docs/production.md` stays as the longer version
- "How I used AI tools", filled in: the plan and the design of the dbt models are mine, I brainstormed
  ideas with Claude, and I asked it to write the code. It also says how I checked its work and that the
  data is synthetic.
- The deliverables table points the production row at the new section.

**Checks**

- `dbt build`: 219 pass, 15 warnings, 0 errors, the same as before, and September is still 394 (374
  new, 20 returning). The write-ups test passes.
- Every link and the new anchor resolve, and the new text has no AI-sounding words or em dashes.
- dbt-duckdb 1.12 supports `delete+insert` and `merge` with DuckDB 1.5.6 (`merge` needs 1.4 or later).
- The commit is mine alone, pushed and merged into `main`.

Section 21's line about leaving the AI section empty is out of date now. presentation_notes.md still
describes this repo, where the AI-tools gap is still open.

Only steps.md and my_approach.md changed here.

## 23. The README rewritten around the sources and each team's numbers (done)

Asked for: a README that explains the project from the start (the sources, the setup and the approach)
before the deliverables, and ends with how to run it. Each team's numbers on their own, every number
saying what it counts, the setup as numbered steps, no dbt setting names, and less text overall. I
showed three layout drafts and then a demo draft first, on a separate `readme-drafts` branch.

**What changed in the new repo** (commit `500c2d1`):

- The README's order: the intro with the answer, the sources (the five files, the two queries and the
  biggest data problems), a diagram of the layers, the seven steps I took, the numbers, the decisions,
  incremental loading in plain words, how I used AI tools, the deliverables, and getting started last.
- The numbers: a summary table, then a table for each team from its query's number to 394. The unit
  sits in brackets where it starts and where it changes: EHR accounts for Finance, CRM contacts for
  Marketing, then unique clients.
- "People" became "unique clients" all through the README. The docs test checks the two renamed labels,
  the 1AC and 1AB rows.
- Getting started is eight numbered steps, with the Windows and macOS/Linux commands shown separately.
  The Ubuntu/Debian note is gone, and the tips and extra commands are folded away.
- Dropped: the folder tree, the long explanations, and the dbt setting names in the production section.
  They stay in `docs/production.md`. The AI-tools section is shorter but says the same thing.

**Checks**

- `dbt build`: 219 pass, 15 warnings, 0 errors, and September is still 394 (374 new, 20 returning).
- Both team tables add up row by row, against `rpt_reconciliation`.
- The validation script's three breaks of the docs test are all caught.
- Every link and anchor works, with no em dashes or AI-sounding words.
- The commit is mine alone, pushed and merged into `main`.

The other docs (the reconciliation, the definition and the note) still say "people". The
`readme-drafts` branch and the local `readme_drafts/` folder only hold the drafts, and can be deleted.

Only steps.md and my_approach.md changed here.

## 24. A README in each model folder (done)

Asked for: an explanation of every table, kept in the folder it belongs to instead of the main README.
Before this, a fuller README that explained every model, with the units in the table labels and dashes
in empty cells, was drafted and then undone, since I didn't like it. The drafts branch still has it in
its history (commit `72321e9`). The README's title was also changed on GitHub to "One trusted number:
Solution" (commit `4c748f4`).

**What changed in the new repo** (commit `f87fd7f`):

- A README in `models/staging`, `models/intermediate`, `models/marts`, `models/reports` and
  `snapshots`. Each one says what every model in the folder reads, what one row stands for and what it
  does, and points to the YAML files for the columns and tests.
- They describe what the models do, not today's counts, since the docs test doesn't check these files.
- They explain `as_of` where it comes up, and the marts one explains 1AC and 1AB.
- The main README has one new line in "How it's set up" pointing to the five files. Nothing else in it
  changed, so it still says Intermediate "does the hard parts".

**Checks**

- dbt also reads `.md` files in these folders, looking for docs blocks. `dbt parse` and `dbt build`
  both ran clean: 219 pass, 15 warnings, 0 errors, and September is still 394 (374 new, 20 returning).
- Every model file in each folder is named in its README, and every link works.
- The commit is mine alone, pushed and merged into `main`.

Only steps.md and my_approach.md changed here.

## 25. The folder READMEs in plain spoken English (done)

Asked for: the folder READMEs read like AI writing. I wanted them in a plain spoken way with short
sentences and no commas. I also wanted every model named so a reader knows it's a SQL file, and the
seven unit tests explained in the folders they belong to.

**What changed in the new repo** (commit `5ccb9c0`):

- All five folder READMEs rewritten in short sentences. None of them has a comma now.
- Every heading is the model's SQL file name, with a link to the code. Each README says in one line
  what a model file is.
- The intermediate README explains its four unit tests and the marts README explains its three. The
  intermediate one notes that the real seed file only has pending pairs, so the unit test is the only
  check on the same-person and different-people cases.
- The main README's pointer to the folder READMEs is now a short list of links.

**Checks**

- `dbt parse` is clean and the docs test passes.
- Every SQL file in each folder is linked from its README, and every link works.
- The commit is mine alone, pushed and merged into `main`.

Only steps.md and my_approach.md changed here.

## 26. A contents list in the README (done)

Asked for: a contents list at the top of the main README, before the sources, so it's easy to see
everything it covers.

**What changed in the new repo** (commit `0bfa9c4`):

- A Contents section right after the opening paragraph. It links to every section in order, with the
  three parts of "The numbers" indented under it.

**Checks**

- All 12 links go to a real heading, in the same order as the headings. No other link in the README
  broke.
- The docs test passes.
- The commit is mine alone, pushed and merged into `main`.

Only steps.md and my_approach.md changed here.

## 27. A README in every folder (done)

Asked for: a small README in every folder of the new repo, so clicking a folder on GitHub shows what
it's about. Written in a plain spoken way.

**What changed in the new repo** (commit `3095786`):

- 13 new READMEs: analyses, data, docs, macros, models, models/staging/ehr, models/staging/crm,
  models/reports/baseline, models/reports/reconciliation, queries, seeds, tests and validation. With the
  five from before, all 18 folders have one.
- Each says what the folder is for and what every file in it does, in short sentences with no commas.
  The ones in subfolders point up to the folder README that has the detail.

**Checks**

- Every tracked file is named in its folder's README, and every link and section link works.
- No curly braces in any of them, since dbt reads markdown files in its folders as docs.
- `dbt parse` is clean, and a full `dbt build` gives 219 passes, 15 warnings and 0 errors. September
  is still 394: 374 new and 20 returning.
- The commit is mine alone, pushed and merged into `main`.

Only steps.md and my_approach.md changed here.

## 28. The renamed CRM column called a column (done)

Asked for: the README said the incremental CRM export "renamed its link to the EHR". A reviewer can't
tell what a link is. It's a column, so say so, in the README and in every folder README, and check
for anything else worded like that.

**What changed in the new repo** (commit `e6b68f8`):

- The README now says the incremental export renamed the column that holds each contact's EHR client
  id (`ehr_client_id` became `ehr_patient_id`).
- It also says how that loses Marketing 109 contacts. The query stacks the two exports by column name,
  so every incremental row ends up with an empty `ehr_client_id` and gets dropped.
- The other "link" wording went the same way: staging "mapped back", the Marketing table row, the
  production section, and the models, staging, staging/crm and intermediate READMEs.
- The intermediate README now says what the three-account unit test checks: one account matching each
  of the other two makes all three one client. I checked that against the made-up accounts in the test.

**Checks**

- No README uses the word link for that column anymore, and the folder READMEs still have no commas.
- Every link in all 19 READMEs works, `dbt parse` is clean and the docs test passes.
- The commit is mine alone, pushed and merged into `main`.

**Still worded that way, outside the READMEs:** the note to the finance lead, reconciliation.md,
data_issues.md and the data quality report's name for the issue, plus some YAML descriptions and SQL
comments. I left those for now.

Only steps.md and my_approach.md changed here.

## 29. The blueprint README made the main README (done)

Asked for: make the blueprint draft the main README, put each deliverable in the Deliverables table in
bold, give the page proper spacing, then merge it and push it.

**What changed in the new repo** (commit `5a9669b`):

- The README opens with the blueprint picture, and each section starts with its own header picture.
  How I solved it shows the seven steps as a picture with the same steps as text in a fold. The chart
  of how 369 and 234 both become 394 closes the page.
- Every line of text from the old README is kept. Empty table cells show a dash, and each deliverable
  is in bold.
- A line of space sits above every section header and under the top picture, so the sections no longer
  run into each other. Under the top picture it takes two line breaks, since the first one only ends
  the picture's line.
- The 24 pictures moved into a new `assets` folder under names that say what each one is: `title`,
  `header-01-sources` to `header-09-getting-started`, `steps` and `bridge`, each in light and dark. The
  folder has a README like every other folder.

**Checks**

- A script compared the new README with the old one. The only lines that went are the title and the
  nine section headings, now pictures, and the table rows that gained a dash or bold text.
- I tried the spacing on the drafts branch first. Then I checked the README on the repo's front page in
  light and dark mode: all 12 pictures load and switch with the theme.
- Every link in all 20 READMEs works, `dbt parse` is clean and the docs test passes.
- The commit is mine alone, pushed and merged into `main`. The drafts branch is still there.

Only steps.md and my_approach.md changed here.

## 30. A heading for the README and the right words on its pictures (done)

Asked for: give the README a heading again, and fix "+133 bugs" on the picture, since those aren't
bugs.

**What changed in the new repo** (commit `2075686`):

- The README starts with its heading, One trusted number: Solution, above the top picture.
- +7 and +133 are the accounts and contacts the bug fixes add, not the number of bugs. The top picture
  now says "+7 from bug fixes", "+18 after the close", "+133 from bug fixes" and "+27 from the
  definition". I measured each label so it ends before the dbt box.
- The closing chart had the same problem ("+133 bugs fixed", "+27 definition choices"). It now says
  "+7 from bug fixes", "+133 from bug fixes" and "+27 from definition choices". Its "+18 documented
  after Finance's close" became "+18 from changes after Finance's close", because one of those changes
  is a deleted account, not a visit. The chart's text description in the README matches.

**Checks**

- With the font data left out, the only changes in the four pictures are those labels and the legend
  spacing they push along.
- On the live page the heading shows, all 12 pictures load, and the new labels show in light and dark
  mode.
- The docs test passes, and the commit is mine alone, pushed and merged into `main`.

**Still open:** the README's summary table says "Bugs fixed +7 +133" the same way. It's one of the five
fixes waiting for a yes.

Only steps.md and my_approach.md changed here.

## 31. Numbers on the section headers and the heading in the middle (done)

Asked for: show just 1 2 3 4 on the section headers, not "sheet", and put the heading One trusted
number: Solution in the middle.

**What changed in the new repo** (commit `90f46c6`):

- The nine section headers show just their number, 1 to 9, where SHEET 01 to SHEET 09 used to be.
- The SHEET 01 OF 01 box at the bottom right of the top picture is gone too, since it was the same
  idea.
- The heading is centered. Markdown can't center a `#` heading, so it's an HTML heading set to the
  middle. It looks the same as before, just centered.

**Checks**

- With the font data left out, the only changes in the pictures are the header labels and the box
  that went.
- GitHub serves all 20 changed pictures with no "SHEET" left in any of them.
- On the live page the heading sits in the middle, all 12 pictures load, and the headers read 1, 2, 3
  and so on in light and dark mode. GitHub keeps pictures for five minutes, so the old ones showed
  for a short while after the push.
- The docs test passes, and the commit is mine alone, pushed and merged into `main`.

Only steps.md and my_approach.md changed here.

## 32. Automation for production, the AI section and units on the closing chart (done)

Asked for: add automation to the production section, meaning continuous integration and a run that
starts whenever a new file is uploaded. In the AI section, say just "I used Claude Code in VS Code",
change "look for holes" to "look for issues" and remove the writing bullet. And say what 369 and 234
are on the closing chart.

**What changed in the new repo** (commit `c54ed64`):

- Before changing anything I pulled in the edit I'd made to the intro on GitHub ("374 of them were new
  and 20 were returning").
- The README's production section has a new part, Automating it. A new file landing starts the run.
  A daily run is the backup, with a freshness check. Every pull request runs `dbt build` with all the
  tests in GitHub Actions before it can be merged. The Running it section of docs/production.md has
  the same three with more detail. It's described, not built: the repo has no CI workflow.
- The AI section now opens "I used Claude Code in VS Code." The Code bullet says "look for issues
  before committing". The Writing bullet is gone.
- The closing chart's title is now "How 369 EHR accounts and 234 CRM contacts both become 394 unique
  clients". The font went from 22 to 20 so it fits on one line. Its text description in the README
  and the assets README say the same.

**Checks**

- With the font data left out, only the chart's title and description changed.
- All 208 local links in the 28 markdown files work. There are no em dashes, and the assets README
  still has no commas.
- The docs test passes. On the live page the new part, the AI section and the chart's new title show
  in light and dark mode.

I also answered questions in chat about `rpt_data_quality`, `as_of`, the 21 issues that can't change
the number, definition choices, the month-end close and docs/definition.md. Nothing changed for those.

Only steps.md and my_approach.md changed here.

## 33. The next steps: explain the data challenges and share one dashboard (done)

Asked for: drop "get the definition signed off" from the next steps and explain the data challenges to
the finance and marketing leads instead. Also add a sixth step for a dashboard both teams share.

**What changed in the new repo** (commit `7d8d643`):

- Step 1 is now "Explain the data challenges to the finance and marketing leads". It shows them why
  their two numbers differ: the renamed CRM column, rows that load out of order, clients with more than
  one account and visit results that keep arriving after the close. Then it goes through the choices
  that change the number, especially whether returning clients count and when a month becomes final.
- Step 6 is new: one dashboard for both teams instead of their own queries. It reads
  `first_appointments_monthly` and shows only totals, so Marketing never needs access to patient
  records. Analysts get read-only access to the marts, and the dashboard is registered in dbt as an
  exposure.
- No other file in the new repo mentioned sign-off, so only docs/next_steps.md changed.

**Checks**

- Every line fits the file's width, there are no em dashes, and all 208 local links work.
- The docs test passes, and GitHub serves the new version on `main`.

**Still saying sign-off:** this repo's README ("What I'd do next"), presentation_notes.md,
my_approach.md and my_approach_in_plain_english.md.

Only steps.md and my_approach.md changed here.

## 34. The brief's own words in the Deliverables table, and the README drafts removed (done)

Asked for: use the brief's exact wording in the README's Deliverables table, and remove the README
drafts.

**What changed in the new repo** (commit `26d669b`):

- The left column of the Deliverables table now quotes the brief word for word, like "4. A short list
  of what you'd do next." instead of "What I'd do next".
- The brief lists the reconciliation and the definition as one item, so they're one row now. It links
  to both docs.
- The incremental row quotes the sentence from the brief's Sources section: "You don't need
  incremental materializations, but explain in your README how you would handle these feeds
  incrementally in production."
- The `readme-drafts` branch is deleted on GitHub and locally. Its last commit was `faef1ed`. It only
  held the `readme_drafts/` folder, and nothing on `main` linked to it. The local `readme_drafts/`
  folder is gone too, so the repo now has two branches, `main` and `dbt-project`.

**Checks**

- All 208 local links work, there are no em dashes and the docs test passes.
- On the live page the table shows the brief's words and GitHub lists 2 branches.

Only steps.md and my_approach.md changed here.

## 35. The Deliverables rows in first person (done)

Asked for: wherever the brief's wording says "you" in the Deliverables table, write it as what I do.

**What changed in the new repo** (commit `aa76978`):

- "the definition you would use" became "the definition I would use".
- "what you'd do next" became "what I'd do next", which matches the title of docs/next_steps.md.
- "how to run your project and the decisions you made, including how you used AI tools" became "how to
  run my project and the decisions I made, including how I used AI tools".
- "You don't need incremental materializations, but explain in your README how you would handle these
  feeds" became "I don't need incremental materializations, but I explain in my README how I would
  handle these feeds".
- Rows 1 and 3 had no "you", so they're still the brief's exact words.

**Checks**

- No "you" is left in that column. All 208 local links work and the docs test passes.
- GitHub serves the new rows on `main`.

Only steps.md and my_approach.md changed here.

## 36. September's 394 called the latest number, not final (done)

Asked for: a reviewer pointed out that our files stop at the Nov 1 extract, while September only becomes
final at the next close on Nov 3. The model already says September isn't final, but some docs called 394
final, and the docs test let that through. Their follow-up points: make Nov 3 depend on the close
calendar, name the extract in the Finance note's table, show both splits for the deleted account, and
soften the 4-week fallback.

**What changed in the new repo** (commit `f97bb5c`):

- The README, definition.md and the Finance note call 394 the latest number, from the Nov 1 extract,
  and still preliminary. Nov 3 is the final date only under my assumed close on the 3rd. A fresh
  extract taken at or after that close, and a rebuild, will give the final number.
- definition.md: September's next-close cell is now "-". The week-by-week list ends with 394 at the
  extract (Nov 1) instead of 394 (Nov 3). "A build at Nov 3 already gives 394" is gone: the model
  doesn't cap `as_of` at the extract, so a build set to Nov 3 runs but can't show that close. A new line
  says I tried closes on the 1st, 5th, 10th and 15th and the conclusion holds.
- The Finance note's table says "Latest number, from the Nov 1 extract". The note, the reconciliation
  (steps 5 and 7) and the README's Finance bridge say the deleted account's deletion time is stamped at
  the extract moment, so the split is 376 + 18 or 375 + 19, and the data can't tell which. 394 is the
  same either way.
- The note asks Finance to confirm its close calendar. I trimmed it to stay short: it went from 342 to
  394 words, and "which was close" is gone.
- next_steps.md step 1: ask Finance for its close calendar. If there's no fixed close day, a 4-week wait
  is a proposed fallback, with later changes tracked.
- The docs test: where the model has no number, the document must show a dash, so a made-up number
  fails. The note's label is built from `extract_at`, so a new delivery can't leave an old date in it.
- The validation script has two new breaks: 394 put back in September's next-close cell, and an Oct 31
  extract named in the note.

**What I checked before writing it**

- With the old test, the docs test passed while definition.md showed 394 at a close the model has no
  number for.
- I recounted the month-by-month table with the close on the 1st, 5th, 10th and 15th. On the 3rd my
  recount matched the model for all 42 months. September's number at the close moves (362, 376, 379,
  386 and 390), but no month moved by more than 4 after its next close, and September isn't final under
  any of them.
- In the last 12 final months, a month moved by 4 at most once 4 weeks had passed since it ended. Over
  the 2 days before each one became final (the gap between Nov 1 and Nov 3), 10 didn't change and 2
  changed by 1.
- The account behind Finance's "deleted after the close" step has its deletion stamped at exactly the
  extract moment. Counted as deleted before the close, the close number is 375.

**Checks**

- Full `dbt build`: 219 pass, 15 warn, 0 errors, the same as before.
- The validation script's five docs-test breaks: 5 of 5 caught, the two new ones included.
- All 208 local links work, and no changed line has an em dash.

Only steps.md and my_approach.md changed here.
