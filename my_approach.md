# My approach

Finance and Marketing both report "first appointments" for September 2026. Finance reports **369** and
Marketing reports **234**. My job is to build a model I'd trust, explain the gap, and recommend one
definition.

This page explains how I'm tackling the problem, step by step. [steps.md](steps.md) records what I've
done so far and what each step produced.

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
source. I chose a dbt project on DuckDB, which the brief also asks for, because it:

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
| 11. Fresh-clone run | Clone the repo, follow the README, get the same numbers | To do |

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
