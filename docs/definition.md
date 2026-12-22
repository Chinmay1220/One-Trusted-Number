# Definition of first appointments

**What I recommend:** the headline number is **first appointments completed (1AC)**: distinct people
with a completed initial assessment that started in the month, in New York time. Publish it split into
new and returning clients, with **first appointments booked (1AB)** alongside. A month's number is
preliminary at Finance's close and final at the next month's close.

For September 2026 this gives **394**: 374 new clients and 20 returning clients.

Every number here comes from the dbt models: the options from `rpt_definition_options`, the monthly
numbers from `first_appointments_monthly`, each built with the `as_of` shown.

## The definition

**First appointments completed (1AC)**, the headline number:

- **An initial assessment:** appointment type 101 ("Initial Assessment") or 102 ("Initial Assessment -
  Returning Client"), the two types the EHR marks `initial_assessment`.
- **Completed:** status Occurred, and the appointment isn't deleted.
- **In the month it started,** by calendar month in America/New_York.
- **Counted once per person:** a person's duplicate EHR accounts count as one client.
- **Real client accounts only:** test, internal (`@clinic.internal`) and deleted accounts are left out.

1AC splits into:

- **New clients:** the assessment is type 101, and the person had no completed visit of any type before
  it, on any of their accounts.
- **Returning clients:** everyone else counted, meaning a type 102 assessment, or a type 101 after an
  earlier visit.

**First appointments booked (1AB):** distinct people with an initial assessment booked in the month,
counted on the booking date. The assessment isn't deleted and is on a real client account, whatever
happened to it afterwards.

| September 2026 | At Finance's close (Oct 3) | Final, at the November close (Nov 3) |
|---|---|---|
| 1AC | 376 | **394** |
| New clients | 356 | 374 |
| Returning clients | 20 | 20 |
| 1AB | 589 | 587 |
| Assessments still awaiting a status | 63 | 43 |

The latest data, loaded up to Nov 21, gives the same numbers as the November close.

## Set by the glossary

These aren't open choices: 1AC counts on the appointment start and 1AB on the booking date, both by
calendar month in America/New_York, and both count distinct clients.

## The open choices

Each table shows September's 1AC under each option. Only that one choice changes; the rest stay as
recommended. "Latest" uses every row in the files, and "At close" uses the data as it stood at Finance's
close. The recommended option is in bold.

### 1. The headline is 1AC, completed assessments

| Option | Latest | At close |
|---|---|---|
| **1AC: completed initial assessments, counted on the start** | **394** | **376** |
| 1AB: initial assessments booked, counted on the booking date | 587 | 589 |

Both teams already count visits that happened, and Finance bills completed assessments. A booking that
ends in a cancellation or a no-show isn't a first appointment. 1AB stays alongside as the leading
indicator.

- **Where it lives:** `first_appointments_completed` in `first_appointments_monthly`.
- **To reverse:** report `first_appointments_booked` as the headline.

### 2. A first appointment is an initial assessment

| Option | Latest | At close |
|---|---|---|
| **A completed initial assessment (type 101 or 102)** | **394** | **376** |
| The person's first completed visit of any type | 376 | 361 |

The glossary defines first appointments through initial assessments, and the README says
`initial_assessment` marks a first (intake) assessment. Counting first visits instead, as Marketing does,
counts each person once in their life, so a client who comes back never counts again. In September it
equals 1AC minus the 18 people who had been seen before.

- **Where it lives:** `is_initial_assessment` in `stg_ehr__appointment_types` decides which appointments
  enter `fct_initial_assessments`.
- **To reverse:** count first visits from `fct_appointments`, as `rpt_definition_options` does for this
  option.

### 3. Returning clients count, and are shown separately

| Option | Latest | At close |
|---|---|---|
| **Count them: type 102, and assessments after an earlier visit** | **394** | **376** |
| Leave out type 102 (returning client) | 381 | 364 |
| Only each person's first completed assessment | 376 | 358 |
| New clients only: type 101 with no earlier completed visit | 374 | 356 |

A returning client's assessment is an intake too: it starts a new episode of care, Finance bills it, and
the glossary counts any initial assessment. Splitting 1AC into new and returning clients gives Marketing
its new-client number from the same definition. The type label alone can't make that split: 7 of
September's type 101 assessments followed an earlier visit, 4 of them on another of the person's
accounts.

Most returning clients came back after a real break. 18 of September's 20 had a completed visit
before: their last visit was within the month before for 3, one to six months earlier for 11, and more
than six months earlier for 4. The other 2 have a returning-client assessment but no earlier visit in
the files.

- **Where it lives:** `counts_toward_1ac` in `fct_initial_assessments` has no type condition, and
  `is_new_client` marks new clients. `first_appointments_monthly` reports
  `new_client_first_appointments` and `returning_client_first_appointments`.
- **To reverse:** add `and not is_returning_client_assessment` to `counts_toward_1ac`, or report
  `new_client_first_appointments` as the headline.

### 4. Count people, not accounts

| Option | Latest | At close |
|---|---|---|
| **People: duplicate accounts count once** | **394** | **376** |
| EHR accounts | 394 | 376 |
| People, with the uncertain pairs merged | 394 | 376 |

The glossary counts clients, and 606 people hold 1,214 accounts between them. September's total is the
same either way, but the split isn't: looking up earlier visits per account would call 378 clients new
instead of 374. The 4 pairs that match only on name and date of birth stay separate until someone
reviews them; merging them wouldn't change September.

- **Where it lives:** `person_id` from `int_clients__persons`, with match decisions in
  `seeds/person_match_overrides.csv`.
- **To reverse:** count `client_id` instead of `person_id` in `first_appointments_monthly`. To merge a
  pair, set its decision to `same_person`.

### 5. Leave out test, internal and deleted accounts

| Option | Latest | At close |
|---|---|---|
| **Leave out test, internal and deleted accounts** | **394** | **376** |
| Keep deleted accounts | 395 | 376 |
| Keep test and internal accounts | 396 | 378 |
| Keep every account | 397 | 378 |

Test and internal accounts aren't clients; Finance's 369 includes 2 test accounts. A deleted account is
void in the EHR, the same way a deleted appointment is. An account deleted after the moment the number
is taken still counts, which is why keeping deleted accounts changes nothing at the close.

- **Where it lives:** `exclusion_reason` and `is_excluded_from_metrics` in `dim_clients`.
- **To reverse:** remove the reason from both in `dim_clients`.

### 6. No CRM contact needed

| Option | Latest | At close |
|---|---|---|
| **Not required** | **394** | **376** |
| Required: one of the person's accounts has a live CRM contact | 373 | 333 |

Visits live in the EHR, the system of record. The README says nothing guarantees that every client has
a CRM contact, and requiring one would drop 21 September clients (43 at the close, before later
contacts were linked).

- **Where it lives:** there's no filter; `person_has_crm_contact` in `fct_initial_assessments` marks
  people with a contact.
- **To reverse:** add `and person_has_crm_contact` to `counts_toward_1ac`.

### 7. Deleted appointments don't count

| Option | Latest | At close |
|---|---|---|
| **Leave them out** | **394** | **376** |
| Count them when marked Occurred | 397 | 379 |

The EHR deleted them. 18 deleted September assessments are marked Occurred, but 15 of them belong to
people with another completed assessment that month on the same account, so counting them would add
only 3 people.

Counting them would also change who is new. 24 of September's 374 new clients had an earlier initial
assessment, in July or August, that was marked Occurred and then deleted. They would become returning
clients: 353 new and 44 returning, with the 3 people added.

Whether those deleted appointments took place can't be read from the data: the status says Occurred,
the deletion withdraws it, and the EHR doesn't record why. What the data shows for the 24 points to
entry mistakes. Each was deleted within 3 days of being marked Occurred. For 21 of them, the September
assessment was booked only after the deletion, and 21 went on to more sessions after it. All 24 September
assessments were booked as a regular type 101 assessment, not the returning-client type. Account
98150814 is typical: its July 29 assessment was marked Occurred that evening and deleted the next day,
its Sept 1 assessment was booked on Aug 30, and therapy followed from Sept 8. Finance's query leaves
deleted appointments out too. Only the EHR's change history, or the clinic, can say for certain.

- **Where it lives:** `not is_deleted` in `counts_toward_1ac` and `counts_toward_1ab`.
- **To reverse:** remove that condition.

### 8. Visits without a recorded outcome don't count yet

| Option | Latest | At close |
|---|---|---|
| **Not counted until a status is recorded** | **394** | **376** |
| Counted as completed: the most the number could rise | 420 | 422 |

Their outcome is unknown, so counting them would assume they all happened. Their count is published
alongside instead (`assessments_awaiting_status`: 43 for September now, 63 at the close), so readers can
see how much the number could still move.

- **Where it lives:** `counts_toward_1ac` requires status Occurred.
- **To reverse:** not recommended; the second row shows the ceiling.

### 9. Preliminary at close, final at the next close

| Month | At its close | At the next close | Latest data |
|---|---|---|---|
| July 2026 | 369 | 384 | 382 |
| August 2026 | 335 | 362 | 361 |
| September 2026 | 376 | 394 | 394 |

I assumed each close runs on the 3rd of the following month at 12:00 UTC, the moment Finance's query
uses for September.

Visits are often documented days or weeks after they happen, so a month's number rises after its close:
by 15 for July, 27 for August and 18 for September. By the next close it has settled, and afterwards it
moved by 2 at most. Week by week, September went 376 (Oct 3), 386 (Oct 10), 390 (Oct 17), 393 (Oct 24),
395 (Oct 31) and 394 (Nov 3).

Over the past year, each month's number rose 3–8% after its close, so freezing it at close would
undercount every month. Updating it forever would leave no fixed number. So I'd publish each month at
close as preliminary, with the assessments still awaiting a status beside it, and make it final at the
next close.

- **Where it lives:** the `as_of` variable. `dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"`
  reproduces Finance's close, and `'2026-11-03 12:00:00+00'` gives September's final figure.
- **To reverse:** to freeze at close, publish the close build as final.

## Reproducing the numbers

```powershell
dbt build                                              # every row in the files
dbt build --vars "{as_of: '2026-10-03 12:00:00+00'}"   # at Finance's close
dbt build --vars "{as_of: '2026-11-03 12:00:00+00'}"   # at the November close
```

Then query `rpt_definition_options` and `first_appointments_monthly`. Set the `report_month` variable to
see another month's options.
