# My approach

Finance and Marketing both report "first appointments" for September 2026. Finance reports **369** and
Marketing reports **234**. My job is to build a model I'd trust, explain the gap, and recommend one
definition.

This page explains how I'm tackling the problem, step by step. [steps.md](steps.md) records what I've
done so far and what each step produced. [Section 6](#6-explaining-the-solution) collects the questions
that came up when I walked through the finished project, with my answers, and
[my_approach_in_plain_english.md](my_approach_in_plain_english.md) tells the whole story in plain
English. [presentation_notes.md](presentation_notes.md) has the answers from the final review, the
results of a full re-check, notes for presenting, and ways to improve the project beyond the
deliverables. The structured copy of the project is in
[One-Trusted-Number-Solution](https://github.com/Chinmay1220/One-Trusted-Number-Solution), and
[steps.md](steps.md) sections 21 and 22 say what changed in it.

## 1. Understand the data before modelling it

I profiled each of the five files on its own, the same way every time:

1. What the file is and how it's produced.
2. Each column and what it means.
3. Size and format: rows, columns, types and ranges.
4. A value-by-value check: missing, malformed, duplicated, contradictory or impossible data, and how
   the file links to the others.
5. An overall verdict, listing each issue with its size and severity.

Starting here means every later decision rests on what the data actually holds, not on what the column
names suggest. Three findings shaped the rest of the approach:

- **The appointments file is a load log, not a list of appointments.** The loader writes a new row each
  time it sees a change, so an appointment's current state has to be rebuilt from its history. The
  latest row isn't always right: for 244 appointments, the latest row is an empty booking row loaded
  after the real status, which hides it, and for 3 more it's a status row loaded after the deletion.
  Each row records one stage (booking, status, deletion), so the stage, not the load order, decides
  which row is current.
- **The two CRM exports name the EHR link differently.** The incremental export calls it
  `ehr_patient_id` instead of `ehr_client_id`. Any query that combines the files by column name silently
  loses every link in the newer export.
- **Accounts aren't people.** 610 people hold 1,222 EHR accounts between them, and 95 accounts use
  internal `@clinic.internal` addresses, including test accounts.

## 2. Take both queries apart

I re-ran each team's query one filter at a time, counting what each step kept and dropped, and traced
individual records through it. That shows what each number really measures:

- **Finance (369)** counts EHR client accounts with a completed initial assessment. It uses the data as
  it stood at month-end close on Oct 3, and it takes the month in UTC rather than New York time.
- **Marketing (234)** counts CRM contacts whose first completed one-to-one visit, of any type, was in
  September. It only sees links from the full CRM export, counts deleted appointments as visits, and
  counts contacts rather than people.

I then sorted every difference into one of two groups:

- **Bugs**: a query doesn't do what its own description says. Examples are the UTC month, the lost CRM
  links, deleted visits counted as visits, and statuses hidden by out-of-order rows.
- **Definition choices**: both readings are reasonable, and the business has to pick one:
  - whether a first appointment means an initial assessment or any first visit
  - whether a returning client's assessment counts
  - whether a client needs a CRM contact to be counted
  - whether the number is frozen at close or updated as late statuses arrive
  - whether to count people or accounts

Bugs get fixed. Definition choices get made explicitly, written down, and kept easy to reverse. Each
choice, the September number under each option, and my recommendation are in
[docs/definition.md](docs/definition.md). The reconciliation, a bridge from each team's number to the
trusted one with what every step adds and removes, is in [docs/reconciliation.md](docs/reconciliation.md).

## 3. Choose how to build it

I compared thirteen ways to solve this, from patching both queries to fixing the problems at their
source:

| Option | What it means | Good | Bad |
|---|---|---|---|
| A. Patch both queries | Fix the bugs in each team's SQL file | Quick, and each team keeps its query | Still two definitions, nothing tested, and the problems come back with the next data |
| B. One shared query | Agree on a definition and write one query both teams use | One number | One big untested query that has to solve every data problem inside it |
| **C. dbt project (chosen)** | Clean each file, fix the problems once, build one shared model and test every step | One tested, repeatable number both teams read, and the brief asks for it | The most work up front, and more parts to maintain |
| D. Python pipeline | The same logic in pandas or polars, tested with pytest | Any logic is easy to write, including fuzzy name matching | Harder for SQL analysts to review, and the brief asks for dbt |
| E. Logic in the BI tool | Define the measure in Power BI, Tableau or Looker | Users see it in the tool they already use | The logic is hidden in the tool and hard to test, and cleaning is awkward there |
| F. Monthly spreadsheet | Export both numbers and explain the gap by hand each month | Nothing to build | Manual and error-prone, and nothing gets fixed |
| G. Metrics layer, on top of C | Define the metric once in a semantic layer, such as the dbt Semantic Layer, Cube or LookML | Nobody can write their own version again | One more tool to run |
| H. Point-in-time history, on top of C | Keep every version of each record by load time | Any month can be shown as it looked at close and as it looks now | More complex models |
| I. Identity resolution, on top of C | One master record per person, by rules or a matching tool such as Splink | True counts of people | A wrong merge mixes two patients' records, so it needs review |
| J. Data contracts, on top of C | Enforce column names and types when files arrive | The CRM rename would have failed loudly instead of dropping 5,572 links | Needs the owners of the source systems to agree |
| K. Scheduled pipeline, on top of C | Run it automatically with Airflow, Dagster or dbt Cloud | Repeatable, with alerts | Infrastructure someone has to own |
| L. Fix the problems at the source | Ask the EHR and CRM teams to fix the causes | Fixes it for everyone who uses the data | Slow and outside our control, and old data stays messy |
| M. Two named numbers | Accept two questions and publish both from the same data, with a bridge | Honest, and neither team loses its number | Not one number, and it needs strict naming |

I chose the dbt project on DuckDB (C), which the brief also asks for, because it:

- leaves the raw files untouched and keeps every fix in version-controlled SQL
- separates cleaning, fixing and the metric into layers that can each be tested
- runs the same way on any machine, from one set of commands
- builds one shared model, so each team's number is a filter on it and the two can be reconciled step
  by step

A few ideas from the other options are built in:

- a point-in-time setting (`as_of`) that shows the data as it stood at any moment, such as Finance's
  close
- grouping duplicate accounts into people
- explicit column mapping and tests, so a renamed column fails loudly instead of silently
- a bridge from each team's number to the new one

Fixing the problems at their source, and running the pipeline on a schedule, go on the
[next-steps list](README.md#what-id-do-next).

What my choice costs:

- More work up front than patching the queries, and more parts to look after: 22 models, 3 snapshots
  and 201 tests.
- Every build reads all the files again. That's quick at this size; production would load only new
  rows.
- Some inputs are my inferences, not confirmed facts: the extract moment, the same close time for every
  month, the rule for matching duplicate accounts, and reading deleted appointments as entry mistakes.
  Each is written down and easy to change.
- The definition choices are recommendations. If the teams choose differently, the number moves:
  between 373 and 397 for most single choices.
- DuckDB is a local file with no permissions, so as it stands it isn't ready for real patient data.

## 4. Build in small, checked steps

| Step | What it does | Status |
|---|---|---|
| 1. Set up the project | Python environment, pinned versions, dbt and DuckDB configuration | Done |
| 2. Connect the sources | Each CSV becomes a dbt source, read as text, with every column described | Done |
| 3. Reproduce 369 and 234 | Rebuild both original queries in dbt, unchanged, before changing any logic | Done |
| 4. Staging models | One model per file: clean, cast and flag problems, drop nothing | Done |
| 5. Intermediate models | Rebuild each appointment's current state, combine the CRM exports, group duplicate accounts | Done |
| 6. Marts | One row per initial assessment with every flag a definition needs, plus a monthly table | Done |
| 7. Choose the definition | Show the September number under each open choice, then decide | Done |
| 8. Reconciliation | A bridge from 369, and one from 234, to the new number, one change per row | Done |
| 9. Validation | Tests proven able to fail, edge cases, every month checked, a data-quality report | Done |
| 10. Write-ups | The note to the finance lead, next steps and the README | Done |
| 11. Fresh-clone run | Clone the repo, follow the README, get the same numbers | Done |

Each step ends with a check, and I move on only when it passes. Each finished step is committed on its
own and recorded in [steps.md](steps.md).

## 5. Principles I'm holding to

- **The raw files and the original queries are never edited.** Every fix lives in the dbt project.
- **Prove the starting point first.** Both original numbers are reproduced exactly before anything
  changes.
- **Flag problems; don't drop rows.** A bad record stays visible, with a flag saying why it's excluded.
- **Every known problem gets a test.** Known issues warn; new or growing ones fail the build. Each
  one is listed, with its size, its effect and the fix to ask for, in `rpt_data_quality`.
- **A test counts only once it has been seen to fail.** For every custom test there is a deliberate
  break that it catches, run by `validation/prove_tests_can_fail.py` on copies of the database and the
  project.
- **Rules rest on evidence, and their assumptions are tested.** A fix such as ignoring rows that
  arrive late is backed by a check of the whole history, and by tests that fail if the data stops
  fitting the assumption behind it, instead of silently giving a wrong answer.
- **Results don't depend on the machine.** The database session runs in UTC, and every New York date
  is converted explicitly, so the numbers are the same wherever the project runs.
- **A point-in-time view uses only what was known then.** With `as_of` set, rows loaded later are left
  out, and an account archived or deleted later is still active. An independent recount from the raw
  files confirms the numbers both at Finance's close and with every row.
- **Keep facts, assumptions and decisions apart.** Each assumption and decision is written down with
  where it lives in the code and how to reverse it.
- **Numbers come from the model.** The reconciliation, the note to the finance lead and the README
  quote model output, never hand-typed figures, and `assert_write_ups_quote_the_models` checks every
  table of numbers in them against the models on each build.
- **Treat it as patient data.** The data is synthetic, but examples use IDs, never names, and the marts
  carry ids only.

## 6. Explaining the solution

These are the questions that came up when I walked through the finished project, with the answers I
give. Every number was checked against the models.

### 6.1 The approach in plain English

- **Where it starts:** five files, three from the clinic's records system (EHR) and two from the
  marketing system (CRM), and two queries. Finance's says 369 first appointments in September 2026;
  Marketing's says 234.
- **First, look before building.** I checked every file. The data is messier than it looks: the
  appointments file is a diary of changes whose entries sometimes arrive out of order, the newer CRM file
  renamed its link column, some people have two or three accounts, test accounts sit among real ones,
  and results are often entered days late.
- **Then take the two numbers apart.** I reran each query step by step. The gap has three causes:
  mistakes in the queries, the two teams asking different questions, and timing (Finance pulled its data
  on Oct 3, before every September result was in).
- **So the job is three things:** fix the mistakes, make the timing rule explicit, and get both teams to
  agree on one question.
- **Build it like an assembly line:** bring the files in untouched, clean each one, fix the hard problems
  once (each appointment's real state, the two CRM files combined, duplicate accounts grouped into
  people), build the final tables, then explain: rebuild 369 and 234 exactly, and show step by step how
  each becomes 394.
- **Check everything:** every step has tests, every custom test was shown to fail when its rule is
  broken, every month was recounted independently, and a fresh copy from GitHub gives the same numbers.
- **Hand over:** the number (394), the two bridges, the definition choices for the teams to sign off, a
  note for the finance lead and the next steps.
- **In one sentence:** patching the queries would fix September once; one cleaned, tested model fixes the
  data for every month, gives both teams the same number, and proves every step from their numbers to it.

### 6.2 The result

- September 2026 had **394** first appointments completed (1AC): 374 new clients and 20 returning. 587
  people booked one (1AB), and 43 assessments still had no result.
- At Finance's close on Oct 3, the same definition gave 376. A month's number is preliminary at its close
  and final at the next close.
- Both teams' numbers become 394:

| Team | Their query | After fixing its bugs | Then | Trusted number |
|---|---|---|---|---|
| Finance | 369 | 376 (+7) | +18 from records entered after its close | 394 |
| Marketing | 234 | 367 (+133) | +27 from a different definition | 394 |

### 6.3 Why 369 and 234 keep coming up

- They're what the teams' own queries return on these files, and the brief asks for them to be
  reconciled.
- They never change: the files are one extract, and Finance's query stops at a fixed moment. The
  baseline models rebuild both queries, and a test checks on every build that they still give 369 and
  234.
- Reconciling means explaining, step by step, how each number becomes 394, so the whole gap is accounted
  for. Without it there would be three numbers that don't match, neither team would know why its number
  changed, and nobody could check 394.
- Once both teams accept the definition, every month is read from the monthly table. The old numbers are
  only needed to explain this one disagreement.

### 6.4 What a baseline model is

- A team's original query rebuilt inside dbt with its logic unchanged, bugs included:
  `baseline_finance_clients` (369) and `baseline_marketing_contacts` (234). "Baseline" means the starting
  point every change is measured from.
- Only three things differ from the original files: `source()` replaces `read_csv`, the model returns
  the clients or contacts it counts instead of one number, and the trailing semicolon is gone.
- Marketing's baseline combines the two CRM sources with `UNION ALL BY NAME`, which matches columns by
  name like the original's `union_by_name`. So its bug stays: the incremental file's link is in
  `ehr_patient_id`, `ehr_client_id` is blank on all 7,916 of its rows, and the filter drops them.
- They read the raw files, not staging, so later cleaning can't change them.

### 6.5 Correcting Marketing's query isn't enough

Fixing its three bugs one at a time, in a copy of the query:

| Fix | Contacts |
|---|---|
| As written | 234 |
| Read the link in both CRM files | 343 |
| Use each appointment's furthest stage | 344 |
| Don't count deleted appointments as visits | 367 |

The other 27 aren't bugs. The query asks a different question: it counts CRM contacts rather than
people, needs a CRM contact, looks only at the account the contact is linked to, counts a first-ever
visit of any type rather than a completed initial assessment, and keeps deleted accounts. Changing those
one at a time gives −8, −3, −1, +21 and +18, ending at 394.

Even corrected, a query goes wrong again when the data changes, and silently:

- The month and the file names are written into it, so it needs editing every month and misses new
  exports.
- If a future export renames a column again, combining the files by name leaves it blank, with no error.
- Nothing warns when a known problem grows or a new one appears.
- A month's number keeps moving as late results arrive, with no rule for when it's final.
- Two teams' query files drift apart again after the next change.

That's why the number comes from the dbt project, where these cases are handled or stop the build.

### 6.6 What dbt does here

- I write SELECT statements as model files. `dbt build` fills in `ref()`, `source()`, the macros and
  `as_of` with plain SQL, runs each model on DuckDB in dependency order to create a view or a table, then
  runs the tests.
- For example, `select * from {{ ref('fct_initial_assessments') }}` was sent to DuckDB as
  `create table ... as (select * from "one_trusted_number"."main"."fct_initial_assessments" ...)`,
  built under a temporary name and then swapped in.
- DuckDB stores the data and runs the queries. dbt doesn't store data, load new files, run on a schedule
  or show dashboards.
- The logic, the bug fixes and the definition, is mine, in the SQL files. Without dbt the same SQL would
  have to be run by hand, 22 files in the right order, with every test checked by hand.

| Command | What it does |
|---|---|
| `dbt run` | Builds the models only |
| `dbt test` | Runs the tests only |
| `dbt seed` | Loads the seed file |
| `dbt build` | All three in dependency order, skipping models that depend on a failed test. This project uses it |

### 6.7 How the project is laid out

```
dbt_project.yml, profiles.yml     settings and the DuckDB connection
packages.yml, package-lock.yml    dbt_utils 1.4.2
requirements.txt                  pinned Python packages
data/                             the 5 raw files (never edited)
queries/                          the 2 original queries (never edited)
models/staging/ehr/, crm/         sources and the 4 cleaning models
models/intermediate/              5 models that fix and combine, plus unit tests
models/marts/                     the 4 final tables, plus unit tests
models/reports/                   3 reports, plus baseline/ (2 models) and reconciliation/ (4 models)
macros/                           timestamps.sql, phones.sql
seeds/                            person_match_overrides.csv
tests/                            16 custom tests
analyses/                         an independent recount in plain SQL
validation/                       prove_tests_can_fail.py
docs/                             definition, reconciliation, note to the finance lead
```

Names follow one pattern: `stg_` for staging, `int_` for intermediate, `dim_` and `fct_` for marts and
`rpt_` for reports. In each folder the YAML files start with `_`. [steps.md](steps.md) records which
files each build step added.

### 6.8 What the database holds

| Layer | Stored as | Count |
|---|---|---|
| Staging | Views | 4 |
| Intermediate | Views | 5 |
| Marts | Tables | 4 |
| Reports | Tables | 9 |
| Seed | Table | 1 |

A view keeps only its query: reading `stg_ehr__clients` reads `data/ehr_clients.csv` and cleans it on
the spot. A table keeps its rows. The data is small, so there's no need to store cleaned copies.

The outcome is `first_appointments_monthly`, one row per month, 43 months from May 2023 to Nov 2026:

| Column | September | Meaning |
|---|---|---|
| `first_appointments_completed` | 394 | 1AC, the headline number |
| `new_client_first_appointments` | 374 | Of those, first-time clients |
| `returning_client_first_appointments` | 20 | Of those, returning clients |
| `first_appointments_booked` | 587 | 1AB, counted on the booking date |
| `assessments_awaiting_status` | 43 | Assessments with no result yet |
| `excluded_test_or_internal_assessments` | 3 | Left out: test or staff accounts |
| `excluded_deleted_account_assessments` | 1 | Left out: deleted account |
| `excluded_deleted_appointment_assessments` | 18 | Left out: appointment deleted. 15 of these people count through another assessment |
| `is_month_complete` | true | The month ended before the extract |
| `as_of`, `data_loaded_through` | empty, Nov 21 | No cut-off was used; when the newest row included was loaded |

- Behind it are `fct_initial_assessments` (12,243 assessments), `fct_appointments` (93,961 appointments
  of any type) and `dim_clients` (42,856 accounts).
- It isn't built only for September. Every model covers every month. Only the baselines, the bridges
  and the definition options are about September, because the brief is. `extract_at` is tied to this
  delivery of data.

### 6.9 The decisions and why

A few rules weren't mine: the glossary says to count each client once, use New York dates, count 1AC on
the start date and count 1AB on the booking date.

**How I built it**

| Decision | Why |
|---|---|
| dbt on DuckDB | The brief asks for it. Every step is SQL in git, tested and rerunnable, with no server |
| Rebuild 369 and 234 first, and never edit the raw files or the queries | Every change on the way to 394 can then be proven |
| Four layers | Each has one job, and the cleaning is done once and reused |
| Views for staging and intermediate, tables for marts and reports | No extra copies of small data, and the final tables are instant to read |
| Read the files as text and set types in staging | No silent type guessing, and every conversion is written down |
| List columns by name in staging | A renamed or missing column stops the build instead of losing data |
| Flag bad records, never delete them | Every exclusion can be explained and reversed |
| Session in UTC, with the New York conversions written out | The same months on every computer |
| Known problems warn at today's count and fail if they grow | They don't block the build, but any growth gets looked at |
| A person decides uncertain duplicate accounts, in a seed | A wrong merge mixes two people's histories |
| IDs only in the final tables | It's patient data |
| Every custom test broken on purpose, and a test tying the documents to the models | A test that can't fail protects nothing: 82 of 82 breaks were caught |

**How I read the messy data**

| Decision | Why |
|---|---|
| The extract was taken Nov 1, 06:00 UTC; later rows are kept | 2,026 archive dates and 27 CRM updates carry that time. 19 later rows record outcomes from before it, one a September visit |
| A month closes like Finance's: Oct 3, 12:00 UTC for September | It's the cut-off in Finance's query, so "at close" compares fairly with 369 |
| An appointment's state is the furthest stage it reached, not its last row loaded | For 247 appointments the last row to arrive shows the wrong state |
| The incremental export's `ehr_patient_id` is the same link as `ehr_client_id` | Reading by name drops every link in that file: 109 September contacts |
| Same person: same names and birth date, plus a shared phone or email | 42,856 accounts become 42,248 people. Email alone is risky: 135 addresses are shared by different people |
| Test accounts: the exact `ops-testing+N@clinic.internal` pattern | The word "test" also matches a real client |
| Odd timestamps are flagged, not corrected | Correcting would be guessing, and fixing the 224 Dhaka-time starts moves no assessment to another month |
| Any build can be pinned to a moment with `as_of` | So 369 can be checked against the data as Finance saw it |

**What to count** (my recommendations; Finance and Marketing must agree to them)

| Decision | Chosen (394), with the alternative | Why |
|---|---|---|
| Headline | Completed (1AC), not booked (587) | Completed is what happened |
| First appointment | An initial assessment, type 101 or 102 (any first visit: 376) | It's the glossary's definition, and the assessment starts care |
| Returning clients | Counted and shown separately (new clients only: 374) | A returning client starts a new round of care |
| Unit | People (accounts: also 394) | A person with two accounts is one client |
| Test, staff and deleted accounts | Left out (all kept: 397) | They aren't real clients |
| CRM contact | Not required (required: 373) | Visits are recorded in the EHR. Requiring a contact would leave out 21 people who completed a September assessment |
| Deleted appointments | Not counted (counted: 397, with 353 new) | The clinic removed them, and Finance's query skips them too |
| No result yet | Not counted (counted as completed: at most 420) | It might be a no-show |
| When the number is final | Preliminary at close (376), final at the next close | Results arrive late: over the past year, each month rose 3–8% after its close, then moved by 4 at most |

**The order of the bridge:** bug fixes first, then definition choices, then late records. That shows how
much of each gap was plain mistakes: 7 of Finance's 25 and 133 of Marketing's 160.

### 6.10 How the teams get the numbers

Both read the same final tables instead of running their own queries, so their numbers can't disagree.

| Team | Reads | September |
|---|---|---|
| Finance | `first_appointments_completed` | 394 (376 at close) |
| Marketing | `new_client_first_appointments` | 374 |
| Both | `fct_initial_assessments` for the detail, `rpt_reconciliation` for why the old numbers differ | |
| Finance | `rpt_monthly_comparison` for whether a month is preliminary or final | |

- Today that's one line of SQL against the DuckDB file, as in the README.
- In production the tables would live in a shared warehouse, a scheduled `dbt build` would run after
  each load, and the teams would read through dashboards or a monthly export, with read-only access. The
  monthly table would be saved at each close. A table of new clients joined to their CRM contacts, for
  Marketing, is on the next-steps list.

### 6.11 When new data arrives

- **The next load:** keep the delivery exactly as it arrived, in a dated folder (see 6.14). Put the
  files in `data/`, add a new CRM export as a source (sources name exact files), update `extract_at` and
  run `dbt build`. It reads every file again, cleans old and new rows with the same rules, and replaces
  the tables; the snapshots keep what the new files overwrote. Known-problem tests are set at today's
  counts, so a bigger load will probably trip some of them until someone checks the new cases. `as_of`
  can still rebuild any past moment.
- **An extra column** is ignored, because staging lists its columns by name. **A missing or renamed
  column** stops the build with "Referenced column not found".
- **One exception:** appointments staging removes the 913 exact copies by comparing every column
  (`select distinct *`). An extra column that differs between copies, such as a batch number, would keep
  them, and the test "one row per appointment per load time" would stop the build. The fix is to compare
  only the known columns.
- **Nothing warns that a new column has arrived.** A check comparing each file's columns with the
  documented ones isn't built.
- **A new kind of file** needs a source and a staging model. **A new question** on the same data, such
  as therapy sessions per month, needs only a new mart on `fct_appointments`: the cleaning and fixes are
  reused.

More files of the same kind can be read in three ways:

| How they're read | Extra column | Renamed column |
|---|---|---|
| Each file as its own source (how the CRM exports work now) | Ignored | The build stops |
| One file pattern | Ignored | The build stops: "Schema mismatch between globbed files" |
| One pattern with `union_by_name` | A new column, blank for older files | Silently blank: the trap that lost Marketing's 109 contacts |

### 6.12 Many rows per appointment, or one?

The appointments file is a log: each change adds a row, so there are 181,990 rows for 93,961
appointments. The statuses are Occurred, Cancelled, No-Show, Re-Scheduled and Late Cancellation.

I keep the log as the raw data, because overwriting a single row would lose:

- the right answer when rows arrive out of order: for 247 appointments the last row to arrive is older
  news. Overwriting would hide the status of 244, mostly cancellations but 8 completed visits (Finance's
  bug 2), and undo the deletion of 3
- the ability to rebuild the past, such as Finance's 376 at its close
- corrections: 220 appointments had their status changed, for example No-Show to Occurred
- the story behind odd cases, such as the July 29 assessment marked Occurred and deleted the next day

People read the one-row version, `fct_appointments`. In production it would become an incremental model
keyed on `appointment_id`, which dbt-duckdb supports with `merge` or `delete+insert`. Each changed
appointment's state must still come from all of its rows. If the newest arrival simply wins, the
out-of-order problem comes back.

### 6.13 Privacy and permissions

- Real EHR data is health data: names, birth dates, contact details and the kind of care, here therapy,
  group, family and couples sessions. In the US it's usually protected health information under HIPAA,
  and mental-health records often get extra protection. The clinic's compliance officer sets the exact
  rules. The data in this project is synthetic.
- Marketing needs counts, not patient records. If it needs to link new clients to CRM contacts, it gets
  the minimum, and only with compliance's approval: contact ID, month, new or returning, and no
  appointment types or clinical detail.
- Already in place: IDs only in the marts and reports (checked), IDs in every example, and nothing sent
  to outside services.
- Gaps today:
  - There are no permissions: DuckDB is a local file with no users or roles.
  - Names and contact details sit in 2 staging models and 1 intermediate model.
  - dbt saves the failing rows of every test, and 5 of those saved tables hold 2,421 rows with names,
    birth dates, emails or phones.
  - No test enforces "IDs only".
  - The CSV files are in git, which is fine only because they're synthetic.

In production I'd give each group only what it needs:

| Who | Sees |
|---|---|
| Data team | Raw files, staging, intermediate and saved test failures, with access logged |
| Finance | The final tables and reports |
| Marketing | Monthly counts, plus the minimal contact table if approved |
| Everyone else | Nothing by default |

Along with that: a warehouse with roles and dbt's `grants` setting per model, hashed IDs in shared
tables, saved test failures limited to IDs, a test that fails if a final table gains a personal column,
small counts hidden in widely shared reports, and regular access reviews.

### 6.14 Keeping every delivery, and the snapshots

**Every delivery is kept.** Each file is saved exactly as it arrived, in a folder named by its date, and
is never overwritten. After the build passes, the folder moves to an archive instead of being deleted.
The archive proves what each source sent and when. The five files in `data/` are the first delivery;
they stay where they are because the brief's queries read them there.

**Three snapshots keep the history** ([snapshots/](snapshots/)):

- `snp_ehr_clients` and `snp_ehr_appointment_types` keep every version of the two files that arrive as
  full copies, so the old values a new delivery overwrites aren't lost. A record dropped from a delivery
  gets a final version marked deleted.
- `snp_first_appointments_monthly` keeps each month's numbers whenever a build changes them, so a
  month's preliminary number at the close and its final number at the next close are both kept.

Why they're built this way:

- **The file snapshots are dated by the delivery's extract moment, not by when dbt ran.** The same
  deliveries then always give the same history, and replaying the archive in order rebuilds it exactly.
  A macro replaces dbt-duckdb's snapshot time to do this.
- **The monthly snapshot is dated by the build that recorded it,** because a change of definition
  changes the numbers without a new delivery. It's the one table that can't be rebuilt, so it needs a
  backup.
- **They record the raw files, every column compared,** because cleaning rules can change and the
  clients file's `updated_at` can't be trusted.
- **Guards:** a file snapshot runs only after its staging checks pass, and refuses a changed delivery
  that doesn't come with a later `extract_at`. The monthly snapshot waits for both, and a build with
  `as_of` records nothing. Tests check that every record has one current version, that versions end
  after they start, and that the current versions match the latest data.

I tried all of this on a copy of the project with a simulated second delivery, a stale `extract_at`, an
out-of-order replay, a broken file and a new column; [steps.md](steps.md) section 19 has the results.
The cost: the clients snapshot keeps personal data forever, so it needs the same access limits as the
raw file, and here the history lives in the local database file.
