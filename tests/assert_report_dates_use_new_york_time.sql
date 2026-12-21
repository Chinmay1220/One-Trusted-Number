-- Edge cases for the timestamp helpers in macros/timestamps.sql. Each EHR timestamp, written the way the
-- EHR writes it (local time and its UTC offset), must land on the right date and month in New York time,
-- whatever offset it was written with; and the UTC load and CRM timestamps must read as UTC.
-- Returns every case that comes out differently.

with ehr_cases (case_name, raw, expected_instant, expected_date, expected_month) as (

    values
    ('8 pm on Sept 30 in New York is already Oct 1 in UTC',
        '2026-09-30 20:00:00 -0400', '2026-10-01 00:00:00+00', date '2026-09-30', date '2026-09-01'),
    ('the last second of September in New York',
        '2026-09-30 23:59:59 -0400', '2026-10-01 03:59:59+00', date '2026-09-30', date '2026-09-01'),
    ('midnight starting October in New York',
        '2026-10-01 00:00:00 -0400', '2026-10-01 04:00:00+00', date '2026-10-01', date '2026-10-01'),
    ('10 pm on Aug 31 in New York is already Sept 1 in UTC',
        '2026-08-31 22:00:00 -0400', '2026-09-01 02:00:00+00', date '2026-08-31', date '2026-08-01'),
    ('9:30 pm on Aug 31 for a Pacific client is Sept 1 in New York',
        '2026-08-31 21:30:00 -0700', '2026-09-01 04:30:00+00', date '2026-09-01', date '2026-09-01'),
    ('just before the clocks spring forward on Mar 8',
        '2026-03-08 01:59:59 -0500', '2026-03-08 06:59:59+00', date '2026-03-08', date '2026-03-01'),
    ('2:30 am on Mar 8 never happened in New York; written in winter time it is 3:30 am',
        '2026-03-08 02:30:00 -0500', '2026-03-08 07:30:00+00', date '2026-03-08', date '2026-03-01'),
    ('the same moment written in summer time',
        '2026-03-08 03:30:00 -0400', '2026-03-08 07:30:00+00', date '2026-03-08', date '2026-03-01'),
    ('1:30 am on Nov 1 happened twice: the first time, in summer time',
        '2026-11-01 01:30:00 -0400', '2026-11-01 05:30:00+00', date '2026-11-01', date '2026-11-01'),
    ('1:30 am on Nov 1, the second time, in winter time',
        '2026-11-01 01:30:00 -0500', '2026-11-01 06:30:00+00', date '2026-11-01', date '2026-11-01'),
    ('11:30 pm on Oct 31, before the clocks fall back',
        '2026-10-31 23:30:00 -0400', '2026-11-01 03:30:00+00', date '2026-10-31', date '2026-10-01'),
    ('8 pm on New Year''s Eve in winter time is already Jan 1 in UTC',
        '2025-12-31 20:00:00 -0500', '2026-01-01 01:00:00+00', date '2025-12-31', date '2025-12-01'),
    ('a start written in Dhaka time: 9 am in Dhaka is 11 pm the day before in New York',
        '2026-09-01 09:00:00 +0600', '2026-09-01 03:00:00+00', date '2026-08-31', date '2026-08-01')

),

utc_cases (case_name, raw, with_milliseconds, expected_instant, expected_date) as (

    values
    ('an EHR load time: Finance''s close', '2026-10-03T12:00:00Z', false,
        '2026-10-03 12:00:00+00', date '2026-10-03'),
    ('a CRM time with milliseconds: 11:59 pm on Sept 14 in New York', '2026-09-15T03:59:59.999Z', true,
        '2026-09-15 03:59:59.999+00', date '2026-09-14')

),

ehr_results as (

    select
        case_name,
        raw,
        cast(expected_instant as timestamptz) as expected_instant,
        {{ parse_ehr_timestamp('raw') }} as actual_instant,
        expected_date,
        {{ to_report_date(parse_ehr_timestamp('raw')) }} as actual_date,
        expected_month,
        {{ to_report_month(parse_ehr_timestamp('raw')) }} as actual_month
    from ehr_cases

),

utc_results as (

    select
        case_name,
        raw,
        cast(expected_instant as timestamptz) as expected_instant,
        case
            when with_milliseconds then {{ parse_utc_timestamp('raw', with_milliseconds=true) }}
            else {{ parse_utc_timestamp('raw') }}
        end as actual_instant,
        expected_date
    from utc_cases

)

select case_name, raw, 'instant' as part
from ehr_results
where actual_instant is distinct from expected_instant

union all

select case_name, raw, 'New York date'
from ehr_results
where actual_date is distinct from expected_date

union all

select case_name, raw, 'New York month'
from ehr_results
where actual_month is distinct from expected_month

union all

select case_name, raw, 'instant'
from utc_results
where actual_instant is distinct from expected_instant

union all

select case_name, raw, 'New York date'
from utc_results
where {{ to_report_date('actual_instant') }} is distinct from expected_date
