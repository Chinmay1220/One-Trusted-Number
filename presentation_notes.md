# Presentation notes

Answers to the questions from the final review, and the results of a full re-check of the project, in
one place to have open while presenting. Checked on Dec 22–23, 2026, against commit `8027e7e`. Every
result below was tested: on throwaway copies of the project, on a fresh clone from GitHub, in a Linux
container, or against the data itself. The checks changed nothing in the project.

Section 9 covers the snapshots added afterwards. With them, `dbt build` gives 219 pass, 15 warnings and
0 errors. The counts in sections 1 to 6 were taken before, when it gave 206 pass. Section 10 lists ways
to improve the project beyond the deliverables.

## 1. Is the dbt project built only for this problem?

It was built for this problem, but most of it would work for other questions on the same data.

- **The general part:** staging and intermediate clean every file and rebuild every appointment's
  history. They don't depend on September or on first appointments.
  - `fct_appointments` holds all 93,961 appointments, from May 2023 to November 2026.
  - `dim_clients` holds every account.
  - `first_appointments_monthly` covers all 43 months.
  - A new question, such as a no-show rate, needs only a new mart on top of these.
- **The September-only part:**
  - the two baseline models: copies of the teams' queries, with September and the Oct 3 cut-off
    written in, as in the originals
  - the four reconciliation models, which explain September's 369 and 234
  - the settings `queries_month` and `finance_close_at`
- `rpt_definition_options` works for any month through the `report_month` setting.

## 2. When more data arrives

### Extra columns

- **They're ignored.** Tested by adding one extra column to all five files: the build passed the same
  way (206 pass, 15 warnings, 0 errors), September stayed at 394, and the original queries still gave
  369 and 234. Staging picks its columns by name.
- **One exception: the appointments file.** Staging removes exact duplicate rows by comparing whole rows
  (`select distinct *`). If the extra column differs on every row, such as a load-batch number, the 913
  duplicates no longer match. Tested: the build stops with 3 errors and skips everything after them, so
  no wrong number comes out. The fix is to compare only the known columns.

### Renamed or missing columns

- **The build stops.** Tested by renaming `phone_number`: the first model that reads it fails with
  "column not found", and the 135 steps after it are skipped.

### Files with other names

- **Why they aren't read:** each source names one exact file. For example,
  `models/staging/crm/_crm__sources.yml` reads
  `data/crm_contacts_incremental_2026-09-15_2026-10-31.csv`. dbt opens only that path, so a new file
  called `crm_contacts_incremental_2026-11-01_2026-11-30.csv` would never be read. That's deliberate:
  staging maps each file's columns by name, so an unexpected file can't slip in unchecked.
- **A new file saved under the same name replaces the old one; it isn't added.** A folder can't hold two
  files with the same name. For a full copy, like the clients file, the number still comes out right,
  but the old copy, and the proof of what it held, is gone. For a file of new rows only, the old rows
  are lost too. The better way is to keep every delivery (below).
- **Three ways to solve it:**
  1. **Add each new file to the sources.** It takes one more entry in the YAML and one more line joining
     it in staging. Simple and safe, but manual for every file.
  2. **Read every file that matches a name pattern,** such as `data/crm_contacts_incremental_*.csv`.
     DuckDB reads them all at once and can record which file each row came from.
     - Tested on the two CRM files: both were read. But it also reproduced Marketing's bug: combining
       files by column name put the second file's link in a separate `ehr_patient_id` column. A pattern
       needs a check that every file has the expected columns.
     - Which files to read depends on the feed. For a log or incremental exports, read them all; the
       models already remove exact duplicates and work out each record's current state. For full copies,
       such as the clients file, read only the newest.
  3. **In production, load each file into a database table as it arrives,** tagged with its file name
     and load time. dbt reads the table and never deals with file names. The README's production
     section describes this.

### Keep every delivery instead of replacing it

- **Never overwrite a delivered file.** Keep every file exactly as it arrived, for example in a dated
  folder such as `data/raw/crm_contacts/2026-11-30.csv`, and move processed files to an archive instead
  of deleting them. That keeps proof of what the source sent and when, lets any past number be rebuilt,
  and protects against a bad delivery.
- **Whether a new file is "just an increment" depends on what the source sends:**
  - **Changes only,** like the CRM's incremental export: yes. Each file adds rows. Read all of them
    together, and each record's latest version wins. Every file must be kept, because dropping an old
    one loses data.
  - **A full copy each time,** like the EHR clients file: no. The new file already holds everything.
    Reading old and new together would hold every account twice, and an account removed from the newest
    copy would still show up. So the model reads only the newest copy. The old copies are the history:
    comparing two copies shows what changed or was removed, which is what a dbt snapshot does. The
    project now has those snapshots (section 9).
  - **A log,** like the EHR appointments file: read every file, whether each delivery repeats the whole
    log or holds only new rows. Staging removes rows that are exact copies of each other, as long as the
    copies match on every column (see the exception under "Extra columns").
- **The CRM already works this way:** the full export and the incremental export are both kept and read
  together. Each EHR file has only one delivery so far.
- **The cost:** every old file keeps personal data, so keeping them needs access limits and a rule for
  how long they're kept.

### Other file types, like .json

- **DuckDB reads CSV, JSON and Parquet directly.** Excel needs an extension, which wasn't tested.
- **The project reads only what each source says, and every source says "read CSV".** A .json file is
  ignored until its source is switched to read JSON.
- **Tested:** the appointment-types file was turned into JSON, the CSV was deleted, and that one source
  entry was changed (3 lines of YAML). The full build passed (206 pass, 15 warnings, 0 errors) and
  September was still 394. Nothing after the source had to change, because the columns kept their names.
- **Watch for nested JSON:** staging would have to unpack it, as it already does for the CRM's email and
  phone lists, which are JSON inside the CSV.

### Settings to update with new data

- `extract_at` must be set to the new extract's moment.
- The 14 known-problem limits are set at today's counts. More data will push some of them over, which
  stops the build until someone reviews the new cases and raises the limit.

## 3. Is it automated?

No. Nothing runs on its own, and the repo has no scheduler or CI.

- `dbt build` is run by hand. Each run rereads every file, so after new files arrive, update
  `extract_at` and run it again.
- To automate it, something has to run `dbt build` after each delivery:
  - for something simple: Windows Task Scheduler, cron, or a scheduled GitHub Actions workflow
  - in production: an orchestrator such as Airflow or Dagster, or dbt Cloud jobs
- `dbt source freshness` would warn when a feed stops arriving. It isn't set up yet; the README lists it
  in the production plan.

## 4. Empty values and what the checks cover

### How empty values are read

- **An empty field, or `""`, becomes NULL.** Tested.
- **A field holding only a space, or the words `null`, `NULL` or `N/A`, stays as text.** Tested.
- **Staging also turns blank text into NULL** for four columns: status, timezone, type category and CRM
  link.
- **All five files were scanned.** No field holds only spaces or a word like "null". The only
  empty-looking values are empty lists, `[]`, in the CRM email and phone columns. Staging reads them as
  "no email" or "no phone", and flags the 315 contacts that have neither.

### What's empty in the data, and what it means

Every NULL in the data means "not set" or "hasn't happened":

- **Clients:** 23,428 accounts have no timezone and 530 have no phone. Archive and deletion dates are
  empty for accounts that were never archived or deleted.
- **Appointments:** 94,430 rows have no status yet; these are bookings. The deletion date is empty unless
  the appointment was deleted.
- **Appointment types:** type 601, "Intake Consultation (Free)", has no category, so it isn't an initial
  assessment.
- **CRM:** 15,435 + 2,344 contacts have no EHR link, because they aren't clients yet.

### Nothing is guessed

No missing value is replaced with a made-up one. The only fills are:

- a comparison with nothing becomes "no" in a yes/no flag
- a missing email or phone list becomes an empty list
- a month with no records shows 0

### What the checks cover

They cover everything the numbers depend on, but not every column.

- **95 not-null tests** cover the columns that must always have a value: every id, the dates that must
  exist (account created, appointment booked, start, loaded), birth date and email.
- **Columns that may be empty by design aren't required:** status, timezone, phone, archive and deletion
  dates, and the CRM link. Where an empty value matters, it's counted and flagged, like the 43 September
  assessments still awaiting a status.
- **The gap: first and last names aren't tested for empty values.** None is empty today. But person
  matching uses names, so an empty name would stop two accounts from matching, and that person would be
  counted twice. Not-null tests on both names would close it.

## 5. Does it run on Mac and Linux?

- **Linux works; it was tested.** In a Linux container (Debian 13, Python 3.12), the repo was cloned
  from GitHub and the README was followed word for word:
  - the packages installed, and `dbt build` gave 206 pass, 15 warnings, 0 errors
  - 394 (374 new, 20 returning), and 369 and 234 from the original queries, including with the brief's
    `duckdb < file` command
  - the recount from the raw files, the build at Finance's close (376), the docs site, and the
    test-break script (71 of 71 caught) all worked
- **The README's first command fails on a plain Ubuntu machine.**
  - Ubuntu 24.04 has `python3` but no `python`, so `python -m venv .venv` fails.
  - `python3 -m venv` also fails until the `python3-venv` package is installed.
  - Macs also have `python3` rather than `python`.
  - Once the environment is activated, `python` works and the rest of the README runs as written.
- **macOS wasn't tested.**
  - Every package has builds for Apple Silicon and Intel Macs (checked on PyPI).
  - There's no Windows-only code: the files are stored with Unix line endings, the documents test
    accepts both kinds, links and file names match in exact case, and the test-break script picks the
    right dbt for the system.
  - From general knowledge, not tested: the `python3` that comes with Apple's developer tools has long
    been version 3.9, older than the 3.11 the README requires. A Mac user may need Python from
    python.org or Homebrew.
- **The README fix:** in "Run it", add the Mac/Linux version of the first line, `python3 -m venv .venv`.
  Note that Ubuntu and Debian first need `sudo apt install python3-venv`, and that Python must be 3.11
  or later.

## 6. The full check

### What was tested, and passed

- **The given files are unchanged.** The five data files and two queries are byte-for-byte as delivered.
- **A fresh clone from GitHub works** on Windows with Python 3.14, following the README exactly:
  - everything installed
  - `dbt build`: 206 pass, 15 warnings (all known data problems), 0 errors
  - the same result when built at Finance's close
- **The numbers:**
  - Now: 394 (374 new, 20 returning), 587 booked, 43 awaiting a status.
  - At Finance's close: 376 (356 new), 63 awaiting a status.
  - The original queries give 369 and 234, including with the brief's own `duckdb < file` command.
- **The independent recount** from the raw files agrees now, at the close, and at the extract moment.
- **The test-break script** caught 71 of 71 breaks, so all 67 custom tests are proven able to fail.
- **The settings match the data:**
  - Extract moment: 2,026 archive dates and 27 CRM updates are stamped exactly Nov 1 06:00 UTC, and the
    last status change came half an hour before.
  - The close time matches Finance's query, and the timezone matches the glossary.
- **The seed is complete.** It holds exactly the 4 pairs that match only on name and birth date.
- **No gaps in the data:** no appointment points to a missing client, every counted assessment has a
  person, and new plus returning add up with nobody in both.
- **Every number in the documents is right.** The build checks the tables. Every number in the sentences
  was checked by hand, such as the weekly September series (376, 386, 390, 393, 395, 394), the 58/51
  split and the 24 deleted assessments.
- **Links and docs:** all 43 links work, and `dbt docs generate` works.
- **Privacy:** no client name, email or phone appears outside `data/`. The only matches were the
  clinic's "Test Patient" test accounts.
- **Authorship:** every commit has a single author and no co-author lines.

### The tricky parts of the problem, and how each is handled

- **Months in UTC instead of New York time:** Finance's bug, fixed (+8, −1).
- **The load log arrives out of order,** so the latest row isn't the latest state. Fixed with the
  furthest-stage rule (Finance +2, Marketing +1).
- **Finance's cut-off at the close:** 19 more visits were documented after it, and 1 account was deleted
  after it (+18 in all). Handled by "preliminary at close, final at the next close".
- **The CRM's second export renamed its link column:** Marketing lost 109 contacts. Fixed in staging.
- **Deleted appointments:** Marketing counted them (+26, −3). They're left out.
- **Test and staff accounts:** Finance counted 2. Marketing's filter checks CRM emails, which never
  contain `clinic.internal`. They're left out.
- **Duplicate accounts:** grouped into 606 people, with 4 pairs waiting for a decision.
- **Returning clients:** type 102 is also an initial assessment, and 7 type 101 assessments came after an
  earlier visit. They're counted and shown separately.
- **Rows dated after the extract:** 2,438 rows loaded up to Nov 21, plus 9 accounts and 21 CRM contacts.
  Flagged; they don't change September.
- **913 exact duplicate rows:** removed.
- **The brief's fifth deliverable:** not handled yet; see below.

### What still needs attention

1. **The AI-tools deliverable is missing.**
   - The brief's fifth deliverable asks for a README covering how to run the project and the decisions,
     "including how you used AI tools". The README covers the first two, but not AI tools.
   - That line was removed from the README's copy of the brief in commit `8250b24`, and the README says
     the brief is "unchanged" (lines 18 and 250).
   - The interviewer has the original brief, so they will look for it.
   - The fix: restore the line, and add a short README section on how AI tools were used.
2. **"Final" is used one step too early.**
   - The table in [docs/note_to_finance_lead.md](docs/note_to_finance_lead.md) (line 13) says "Trusted
     number, final: 394", and [docs/definition.md](docs/definition.md) (line 225) calls the Nov 3 build
     "September's final figure".
   - By the project's own rule, September becomes final at the Nov 3 close, but the data was extracted
     on Nov 1. `rpt_monthly_comparison` itself marks September as not final.
   - Better: "394, latest; final at the Nov 3 close".
3. **Small wording points.** The numbers are right; the words are slightly loose:
   - The note, line 5: "the other 18" is 19 late visits minus 1 deleted account.
   - [int_appointments__history.sql](models/intermediate/int_appointments__history.sql), line 10: a late
     booking row hides the status in 244 appointments, not 246, because in 2 of them a later row
     arrived after it. The README's wording is right.
   - [my_approach.md](my_approach.md), section 1: "610 people hold 1,222 EHR accounts" counts name and
     birth date only. The model has 606 people with 1,214 accounts.
   - [docs/reconciliation.md](docs/reconciliation.md), line 64: the "16" takes Oct 1 in UTC, as Finance
     does. In New York time it's 15.
   - The note is 326 words with its table, a little over half a page.
4. **Personal data in saved test failures.** dbt keeps the rows each test flags. Five of those saved
   tables hold 2,421 rows with names, birth dates, emails and phones, inside the local database file.
   That file isn't in git, but with real patient data this should be switched off for staging tests.
5. **Names aren't tested for empty values** (section 4).
6. **The README's first command needs a Mac/Linux version** (section 5).

## 7. Presenting on GitHub

### How to showcase the repo

The repo is public, `main` is the default branch, and both branches point to the same commit. Share the
`main` link: the README is the landing page.

1. **Fix the AI-tools deliverable first** (section 6).
2. **Keep the README's order.** The answer and key numbers come first, then the deliverables table, how
   to run it, the details, and the brief. A reviewer sees the answer on the first screen and can go as
   deep as they like.
3. **Add a "How to review" line at the top:** read the note to the finance lead, then
   `docs/reconciliation.md`, then `docs/definition.md`, and run `dbt build` to check.
4. **Add a one-line GitHub description.** It's empty now.
5. **Move the notes out of the top level.** `my_approach.md`, `my_approach_in_plain_english.md`,
   `steps.md` and this file are working notes. Put them in a `notes/` folder (and fix the README links)
   or leave them out, so the top level shows only the deliverables.
6. **Optional extras:**
   - a GitHub Actions workflow that runs `dbt build` on every push, which gives a green check and proves
     it runs on Linux
   - a small diagram of the layers in the README, since GitHub draws Mermaid diagrams
7. **Point to the commit history.** Each commit is one build step.

### Order for a live walkthrough

1. The answer: 394.
2. The two bridges and their three causes.
3. One record, appointment 900091013, to make the out-of-order bug concrete.
4. The choices that need sign-off.
5. The tests.
6. Production and next steps.

Run `dbt build` before the call.

## 8. What the brief asks, and what the interviewers are likely looking for

### Is automation asked for?

No. The brief asks for:

1. dbt staging and mart models, with tests
2. a reconciliation of the two numbers, and the definition I'd use
3. a half-page note to the finance lead explaining the gap
4. a short list of what I'd do next
5. a README covering how to run the project and the decisions, including how AI tools were used

On loading, it says: "You don't need incremental materializations, but explain in your README how you
would handle these feeds incrementally in production." So production loading only needs explaining, which
the README does, including a scheduled build. Nothing has to run on its own.

### How they'll probably test it

The brief doesn't say. This is a guess at what a reviewer would do:

- **Clone the repo and follow the README** on their own machine, which may well be a Mac. If
  `python -m venv .venv` fails there, that's their first impression (section 5).
- **Run `dbt build`** and expect it to pass, with every warning explained.
- **Compare the number with their own answer.** The data is synthetic, so the problems were planted on
  purpose, and they likely have an answer key: the right number and the list of planted problems. They'd
  check that each one was found and that every part of the gap is explained.
- **Trace one record:** pick a client from a bridge and ask why it's in or out.
  `rpt_reconciliation_changes` answers that by id.
- **Ask "what if":** a different definition, the number at Finance's close, a new column or a renamed
  file. `rpt_definition_options`, the `as_of` setting and section 2 cover these.
- **Read the note to the finance lead** the way a non-technical reader would.

### What they're likely looking for

- **The planted problems found** (the tricky parts in section 6), and every part of 369 → 394 and
  234 → 394 explained.
- **A model you'd trust:** tests on the rules the number rests on, not only on keys; runs that give the
  same result every time; one source of truth both teams can use.
- **Judgment:** a clear definition with its trade-offs, and the choices that need a business decision
  flagged instead of made silently.
- **Communication:** a short, plain note a finance lead can act on.
- **Production thinking:** late and out-of-order data, history, incremental loads and monitoring.
- **Focus:** the brief sets a short time budget, so they may ask what was prioritized and what was left
  for later.
- **Honesty about AI tools,** which the brief asks for directly.

### Questions to be ready for

- **Why 394, and not 369 or 234?** Both queries have bugs, they use different definitions, and Finance's
  stops at its close. Fix the bugs, use one definition and the data as of the extract, and both reach
  394. Finance's gap of 25 is 7 from bugs and 18 from timing. Marketing's gap of 160 is 133 from bugs
  and 27 from definition. The bridges are in `docs/reconciliation.md`.
- **Why count returning clients?** The glossary counts any initial assessment, type 102 is in the EHR's
  `initial_assessment` category and is billable, and Finance's query already counts it. Without
  returning clients the number is 374. This
  choice needs sign-off.
- **How do you know the deleted appointments didn't happen?** The data can't prove it. The evidence
  points to entry mistakes: all 18 September ones were deleted within 3 days of being marked Occurred,
  10 of those 18 clients booked a new initial assessment after the deletion, and Finance's query leaves
  deleted appointments out too. Counting them gives 397. Only the EHR's change history or the clinic
  can say for certain.
- **What if Finance wants to keep 369?** Three bugs in it are worth +7 together, which gives 376 at
  their close. The other +18 is timing: 19 visits were documented after the close, and 1 account was
  deleted after it. Publish the number as preliminary at the close and final at the next close.
- **How would this run in production?** The README's section on loading the feeds incrementally: keep
  every delivery in dated folders and an archive, append the log by load time, snapshots for full copies
  (already built, section 9), a scheduled build, freshness checks and alerts that reach a named owner.
- **How were AI tools used, and how was their output checked?** The brief asks for this in the README
  (section 6, item 1).

## 9. Snapshots and keeping every delivery

Built after the review. The files are in [snapshots/](snapshots/), with their helpers in
[macros/snapshots.sql](macros/snapshots.sql).

### Keeping every delivery

- **Never overwrite or delete a delivered file.** Save each one exactly as it arrived, in a folder named
  by its date, for example `landing/ehr_clients/2026-12-01/ehr_clients.csv`.
- **After the build passes, move the folder to an archive,** for example
  `archive/ehr_clients/2026-12-01/`, instead of deleting it.
- **Why:** the archive proves what each source sent and when. It also lets the history of the files be
  rebuilt by replaying the deliveries in order.
- **The cost:** every kept file holds personal data, so the archive needs access limits and a rule for
  how long files are kept.
- **In this repo** the five files in `data/` are the first delivery, extracted on 2026-11-01. They stay
  where they are, because the brief's queries read them there.

### What the snapshots keep

- **`snp_ehr_clients`:** every version of every client account. The clients file is a full copy each
  time, so a new delivery overwrites the old values; the snapshot keeps them. An account missing from a
  later delivery gets a final version marked deleted.
- **`snp_ehr_appointment_types`:** every version of each type's name, category and billable flag. These
  decide what counts as an initial assessment, so a change must stay visible.
- **`snp_first_appointments_monthly`:** each month's numbers whenever a build changes them. September's
  preliminary number at the close and its final number at the next close both stay, as reported.
- **Not snapshotted:** the appointments file is already a log of every change, and the CRM exports are
  kept as delivered and combined, with each contact's latest version winning.
- **Where they live:** in the database file, in their own schema, `main_snapshots`.

### What happens when a new delivery arrives

1. Save the files in a dated landing folder.
2. Put them where the sources read them, and set `extract_at` to the new extract's moment.
3. Run `dbt build`. Staging checks each file first. Then each file snapshot compares every row and column
   with its current versions and records what changed. Then the models are built, and finally the
   monthly snapshot records any numbers that changed.
4. Move the delivery to the archive.

### The choices, and why

- **The file snapshots are dated by the extract moment, not by when dbt ran.** dbt's default is the
  current time, so the same files would give a different history on every machine and every day.
  Dated by `extract_at`, the history depends only on the deliveries: rebuilding gives the same
  snapshots, and replaying the archive in order rebuilds them exactly. One small macro replaces
  dbt-duckdb's snapshot time to do this.
- **The monthly snapshot is dated by the build that recorded it.** A change of definition changes the
  numbers without a new delivery, and it still needs its own date. So this one table can't be rebuilt
  from the files, and in production it needs a backup.
- **The file snapshots record the raw files, not the cleaned models,** so a later change to the
  cleaning rules can't rewrite the history.
- **Every column is compared,** because the clients file's `updated_at` can't be trusted.
- **A what-if build records nothing:** a build with `as_of` leaves the monthly snapshot alone.

### The guards, each tested

- **A broken file never reaches the history.** Each file snapshot runs only after its staging checks
  pass. Tested with a renamed column: staging failed, and the snapshot was skipped.
- **A changed delivery must come with a later `extract_at`.** A file snapshot refuses new files that
  come with an old moment, and deliveries replayed out of order. Tested both: the build stopped with a
  message saying what to fix, and nothing was recorded.
- **The monthly snapshot waits for the file snapshots.** If they refuse a delivery, it records nothing.
  Tested with an out-of-order replay: the monthly history was untouched.
- **Tests after every build:** one current version per record, every version ending after it starts,
  and the current versions matching the latest data exactly. Each was broken on purpose and caught.

### What was tried on a copy of the project

- **The first delivery:** 42,856 account versions, 8 type versions and 43 months. A rebuild with the
  same files added nothing.
- **A simulated second delivery,** with `extract_at` one hour later. One account's timezone changed, one
  account was dropped, one was added, one type was renamed, and one September assessment was completed.
  Exactly those changes were recorded, dated by the new extract, and September moved from 394 to 395.
- **A what-if build at Finance's close:** the model showed 376, and the snapshots recorded nothing.
- **A delivery with a new column:** every row got a new version once. That's dbt's rule when a column
  is added.
- **Both deliveries replayed on a new database:** the file snapshots came out identical.

### What it costs

- **More parts:** 3 snapshots, 3 helper macros and 10 more tests.
- **Personal data kept forever:** the clients snapshot keeps every old name, phone number and email. It
  needs the same access limits as the raw file, and a rule for how long it's kept.
- **The history lives in the local database file here.** Deleting the file restarts it: the file
  snapshots come back identical after a rebuild, but the monthly snapshot starts again. In production
  the snapshots need a database that's kept and backed up.
- **`extract_at` must move forward with every delivery.** The guard stops the build when it doesn't.
- **A new column gives every row a new version once.**

### How to show it

- The monthly history:
  `duckdb one_trusted_number.duckdb -c "select month, first_appointments_completed, dbt_valid_from, dbt_valid_to from main_snapshots.snp_first_appointments_monthly where month = '2026-09-01'"`
- The types history, which has no personal data:
  `duckdb one_trusted_number.duckdb -c "select id, name, cpt_category, dbt_valid_from, dbt_valid_to, dbt_is_deleted from main_snapshots.snp_ehr_appointment_types order by id"`
- Don't show rows of `snp_ehr_clients` on screen: they hold personal data.

## 10. Ways to improve the project beyond the deliverables

Ideas beyond the five deliverables, roughly in order of value. None of them is built. The README's
"What I'd do next" already covers the definition sign-off, fixing the problems at their source, the 4
possible duplicate pairs, production loading (landing and archive folders, incremental loads, a
schedule, a backed-up database for the snapshots, alerts) and Marketing's report, so they aren't
repeated here.

### Close the open gaps first

- The six items in section 6: the AI-tools part of the README (a deliverable, not an extra), the word
  "final", the small wording points, saved failing rows that hold personal data, an empty-value test on
  names, and the Mac/Linux first command.
- The GitHub tidy-ups in section 7: a one-line description, a "How to review" line, and the notes moved
  into a `notes/` folder.

### Make it easy to run and review

- **Automatic checks on GitHub (GitHub Actions).** Run `dbt deps` and `dbt build` on every push, on
  Linux, macOS and Windows machines. The repo gets a green check, and macOS stops being untested, since
  GitHub provides Mac machines for this.
- **Lock every package version.** `requirements.txt` pins the 4 packages it names, but installing them
  brings in about 60 packages, and the rest aren't pinned, so a later install can get newer versions. A
  lock file, made with uv or pip-tools, makes every install identical.
- **Ready to run in a browser.** A dev container lets anyone open the repo in GitHub Codespaces with
  everything installed. A short script or Makefile could run setup, the build and the checks with one
  command each.
- **Publish the dbt docs site** on GitHub Pages, so reviewers can click through the lineage graph and
  every model's description without installing anything. Add the layer diagram to the README too;
  GitHub draws Mermaid diagrams.

### Keep the definition from drifting

- **Make 1AC and 1AB dbt metrics,** in dbt's semantic layer (MetricFlow). Each team would ask for "first
  appointments completed, by month" by name instead of writing its own SQL, which is how the two numbers
  drifted apart.
- **Contracts on the marts.** Fix the column names and types that reports rely on, so an accidental
  change fails the build instead of reaching a report.
- **Public and private models.** Mark `first_appointments_monthly` and the fact tables as the ones to
  build on, and keep staging and intermediate private (dbt's groups and access settings).
- **Exposures.** List Finance's and Marketing's reports in dbt, so the lineage shows which report uses
  which model, and a change shows who it affects.
- **Versions for a new definition.** When the definition changes after sign-off, publish the new version
  of the model next to the old one, so both teams can switch on the same date.

### Stronger checks

- **Freshness checks.** Warn when a feed stops arriving, from the appointments' `_loaded_at` and the
  CRM's `updated_at`.
- **Alerts for unusual changes.** Flag when a file's row count, or a month's number after its close,
  moves more than usual. Packages such as Elementary do this, and keep a history of test results.
- **SQL style checks.** SQLFluff, run before each commit and in GitHub Actions, keeps every SQL file in
  one style and catches some mistakes early.

### Production and privacy

- **A shared database with permissions.** The local DuckDB file has no users. In a warehouse such as
  Postgres, Snowflake or BigQuery, dbt's `grants` setting could give Marketing the counts but not the
  personal data.
- **Hide personal data after matching.** Once people are matched, hash or drop names, emails and phones
  in the tables people read, and set how long archived files and the clients snapshot are kept.
- **Parquet instead of CSV** once the data grows: smaller files and faster reads, and DuckDB reads
  Parquet directly.

### Better answers for the business

- **A worklist of visits with no result yet.** 43 of September's assessments had started but had no
  status at the extract. A daily list for the clinic would get results recorded sooner, so the number at
  the close is nearer the final one.
- **Better person matching.** Probabilistic matching, for example with the Splink library, and a review
  queue for unclear pairs, instead of fixed rules.
- **A small dashboard** for both teams: the monthly number, preliminary and final, and the two bridges,
  for example in Evidence, Streamlit or Metabase.
- **More metrics from the same tables,** such as the no-show rate and the days from booking to first
  visit, so they start from the same trusted facts.
