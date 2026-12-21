-- Edge cases for the phone helpers in macros/phones.sql: every format seen in the EHR becomes +1 and 10
-- digits, the CRM's format, with any extension split off; a number that isn't a 10-digit US number
-- becomes null rather than a wrong number. Returns every case that comes out differently.

with cases (raw, expected_phone, expected_extension) as (

    values
    ('5551234567', '+15551234567', null),
    ('(555) 123-4567', '+15551234567', null),
    ('555-123-4567', '+15551234567', null),
    ('555 123 4567', '+15551234567', null),
    ('555.123.4567', '+15551234567', null),
    ('+15551234567', '+15551234567', null),
    ('+1 (555) 123-4567', '+15551234567', null),
    ('1-555-123-4567', '+15551234567', null),
    ('15551234567', '+15551234567', null),
    ('5551234567 ext. 2', '+15551234567', '2'),
    ('555-123-4567 ext 12', '+15551234567', '12'),
    ('555-123-4567 EXT.3', '+15551234567', '3'),
    ('+44 20 7946 0958', null, null),
    ('25551234567', null, null),
    ('555-1234', null, null),
    (null, null, null)

),

results as (

    select
        raw,
        expected_phone,
        {{ normalize_phone('raw') }} as actual_phone,
        expected_extension,
        {{ phone_extension('raw') }} as actual_extension
    from cases

)

select *
from results
where actual_phone is distinct from expected_phone
    or actual_extension is distinct from expected_extension
