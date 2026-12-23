# My approach in plain English

This page tells the whole story in plain English: where the problem started, what I found, how I built
the answer and checked it, the other ways I could have solved it, and what my choice costs.
[my_approach.md](my_approach.md) has the details, including the questions that came up when I walked
through the finished project ([section 6](my_approach.md#6-explaining-the-solution)), and
[steps.md](steps.md) records what each step produced.

## 1. Where it starts

- **Five files:**
  - three from the clinic's records system (EHR): clients, appointments and appointment types
  - two from the marketing system (CRM): a full export on Sep 14 and the changes from Sep 15 to Oct 31
- **Two queries:** Finance's says **369** first appointments in September 2026, and Marketing's says
  **234**. Nobody knows which is right, so neither number is trusted.
- **What we're counting:** the brief defines first appointments completed (1AC) as distinct clients
  with an initial assessment that occurred in the month, counted on the appointment's start, using New
  York dates.

## 2. Look at the data before building anything

The data is messier than it looks:

- The appointments file is like a diary: every change adds a row, and rows sometimes arrive out of
  order.
- The newer CRM file renamed its link to the EHR, from `ehr_client_id` to `ehr_patient_id`.
- Some people have two or three accounts, and test accounts sit among the real ones.
- Results are often entered days or weeks after the visit.

## 3. Take both numbers apart

I reran each query step by step. The gap has three causes:

| Cause | Finance (369) | Marketing (234) |
|---|---|---|
| Mistakes in the query | +7 | +133 |
| A different question | None | +27 |
| Timing | +18 | None: it reads all the data |
| Ends at | **394** | **394** |

**Finance's mistakes (+7):**

- Months cut in UTC instead of New York time: +7. UTC put 8 assessments from late on Sep 30 into
  October, and 1 from late on Aug 31 into September.
- Rows out of order: +2. The query trusts the last row to arrive, and for 2 assessments a late booking
  row hid the completed status.
- Test accounts counted: −2.

**Finance's timing (+18):** Finance ran its query on Oct 3. After that, 22 more September assessments
were marked completed, 3 were changed to Cancelled and 1 account was deleted.

**Marketing's mistakes (+133):**

- The renamed link: +109. The query combines the two CRM files by column name, so the newer file's links
  landed in a column it never reads.
- Rows out of order: +1.
- Deleted appointments counted as visits: +23.

**Marketing's different question (+27):** it counts CRM contacts by their first-ever visit of any type.
Changing that one piece at a time:

- count people, not contacts: −8
- look at all of a person's accounts: −3
- leave out deleted accounts: −1
- don't require a CRM contact: +21
- count completed initial assessments in the month, not first-ever visits: +18

The full bridges, with every person each step adds or removes, are in
[docs/reconciliation.md](docs/reconciliation.md).

## 4. So the job is three things

- Fix the mistakes.
- Agree on one question: the definition, in [docs/definition.md](docs/definition.md).
- Set a timing rule: a month's number is preliminary at its close and final at the next close.

## 5. How I built it

Like an assembly line. Each stage has a name in dbt:

| Stage | What happens | In dbt |
|---|---|---|
| 1. Bring the files in | The five files are read as they are and never changed | Sources |
| 2. Clean each file | Types and formats are fixed, and problems are flagged rather than deleted. Only exact duplicate rows are removed | Staging, 4 models |
| 3. Fix the hard problems once | Each appointment's real state, the two CRM files combined, and duplicate accounts grouped into people | Intermediate, 5 models |
| 4. Build the final tables | One row per month, with 394 for September, and one row per assessment behind it | Marts, 4 models |
| 5. Explain it | Rebuild 369 and 234 exactly, then show step by step how each becomes 394 | Reports, 9 models |
| 6. Keep the history | Every version of the client accounts and appointment types, and each month's numbers each time they change | Snapshots, 3 |

One command, `dbt build`, runs all of it in the right order and then runs the tests.

## 6. How I checked it

- Every step has tests: 201 of them, plus 7 unit tests that run the trickiest logic on small made-up
  cases.
- I broke every custom test's rule on purpose to prove the test can fail: 82 of 82 breaks were caught.
- Every month was recounted from scratch in plain SQL, and all 43 matched.
- A fresh copy from GitHub, set up from the README alone, gave the same numbers.
- A test fails the build if a number in the documents' tables stops matching the models.

## 7. In one sentence

Patching the queries would fix September once. One cleaned, tested model fixes every month, gives both
teams the same number, and shows every step from their numbers to it.

## 8. Other ways to solve it

| Option | Good | Bad |
|---|---|---|
| Patch both queries | Quick, and each team keeps its query | Still two definitions, nothing tested, and it breaks again with new data |
| One shared query | One number | One big untested query that has to handle every data problem |
| **dbt project (chosen)** | One tested, repeatable number for both teams, and the brief asks for it | The most work up front, and more parts to look after |
| Python pipeline | Any logic is easy to write | Harder for SQL analysts to review, and the brief asks for dbt |
| Logic in the BI tool | People see it where they already work | The logic is hidden and hard to test |
| Monthly spreadsheet | Nothing to build | Manual and error-prone, and nothing gets fixed |
| Fix the problems at the source | Fixes it for everyone | Slow and outside our control, and old data stays messy |
| Publish two named numbers | Honest, and neither team loses its number | Not one number |

Five more are add-ons to the dbt project rather than alternatives:

| Add-on | What it adds | In this project |
|---|---|---|
| Metrics layer | The metric is defined once, so nobody writes their own version | Not built |
| Point-in-time history | Any month can be shown as it looked at any moment | Built in: the `as_of` setting |
| Identity matching | One record per person | Built in: duplicate accounts are grouped into people, and unclear pairs are left to a person to decide |
| Data contracts | Column names and types are enforced when files arrive | Partly: a missing column stops the build. An agreed contract with the CRM team is on the next-steps list |
| Scheduled pipeline | It runs automatically, with alerts | Not built. It's on the next-steps list |

## 9. Why I chose dbt

- The raw files are never changed, and every fix is SQL in git.
- Cleaning, fixing and counting are separate layers, and each is tested.
- It runs the same way on any machine, from one set of commands.
- Both teams' numbers come from one model, so they can be reconciled step by step.
- The brief asks for dbt with DuckDB.

## 10. What my choice costs

- More work and more parts: 22 models, 3 snapshots and 201 tests.
- Every build reads all the files again. That's quick at this size; production would load only new
  rows.
- Some inputs are my inferences, not confirmed facts: when the data was extracted, the close time for
  each month, the rule for matching duplicate accounts, and reading deleted appointments as mistakes.
  Each is written down and easy to change.
- The definition choices are recommendations that both teams must sign off. Most single choices move
  the number between 373 and 397.
- DuckDB is a local file with no user permissions, so as it stands it isn't ready for real patient
  data.

## 11. Numbers to quote exactly

| Topic | The accurate version |
|---|---|
| September's number | 394: 374 new clients and 20 returning. 587 booked one, and 43 assessments still had no result |
| At Finance's close | 376 on Oct 3, which is preliminary |
| Accounts with no CRM contact | 2,429 real accounts have none, but only 458 of them have a completed visit. Requiring a contact would leave out 21 people who completed a September assessment, so 394 would become 373 |
| The rise after close | Over the past year, each month rose 3–8% after its close (July to September 2026: 4–8%), then moved by 4 at most |
| Rows out of order | 247 appointments. In 244, a late booking row hides a status: 161 Cancelled, 53 Re-Scheduled, 21 Late Cancellation, 8 Occurred and 1 No-Show. In the other 3, a late row would undo a deletion |
