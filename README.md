# One trusted number

Finance and Marketing both report "first appointments" for **September 2026**, and their numbers don't
match. Your job is to build a model you'd trust, explain the gap, and recommend a definition.

All data is synthetic. Budget 3–4 hours. Use dbt with DuckDB; no cloud account is needed.

## Deliverables

1. dbt staging and mart models, with tests.
2. A reconciliation of the two numbers below, and the definition you would use.
3. A half-page note to the finance lead explaining the gap.
4. A short list of what you'd do next.
5. A README covering how to run your project and the decisions you made, including how you used AI tools.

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
