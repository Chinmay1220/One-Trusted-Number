-- The write-ups quote the models. Every table of numbers in README.md, docs/note_to_finance_lead.md,
-- docs/reconciliation.md and docs/definition.md must show what the models give now, so a change in the
-- data or the logic can't leave a stale number in a document.
--
-- Each expected table row is found by its label cells and checked by its numbers. A number may be bold
-- or have words after it ("376 people"). A cell marked ? can hold anything: the build doesn't know it.
-- The default build, with every row, checks the latest numbers. A build at Finance's close checks the
-- "At close" columns of docs/definition.md. A build at any other moment checks nothing, because no
-- document describes it. Numbers in sentences aren't covered; they were checked by hand against the
-- same models.
-- Fails with one row per table row that's missing or stale. The documents are read from the folder dbt
-- runs in, the repo folder, the same way the sources read data/.
--
-- Cells are written as text: a label as it appears, '#' followed by a number, '?' for any value and ''
-- for an empty cell. A number the model doesn't have makes the row fail.

with build as (

    select case
        when {{ as_of() }} = cast('infinity' as timestamptz) then 'latest'
        when {{ as_of() }} = cast('{{ var("finance_close_at") }}' as timestamptz) then 'at_close'
    end as moment

),

documents as (

    select replace(filename, '\', '/') as document, content
    from read_text(['README.md', 'docs/note_to_finance_lead.md', 'docs/reconciliation.md', 'docs/definition.md'])

),

month_numbers as (

    select *
    from {{ ref('first_appointments_monthly') }}
    where month = date '{{ var("queries_month") }}'

),

bridge_totals as (

    select
        bridge,
        max(count_after) filter (where step_order = 0) as original_query,
        cast(sum(change) filter (where category = 'fix') as bigint) as bugs_fixed,
        cast(sum(change) filter (where category = 'definition') as bigint) as definition_choices,
        cast(sum(change) filter (where category = 'timing') as bigint) as after_close,
        count(*) filter (where category = 'timing') as timing_steps,
        arg_max(count_after, step_order) filter (where category <> 'timing') as trusted_at_close,
        arg_max(count_after, step_order) as trusted
    from {{ ref('rpt_reconciliation') }}
    group by bridge

),

-- The changes as the documents write them: +7, 0, −3 (a minus sign), and n/a for a step a bridge lacks.
bridge_text as (

    select
        bridge,
        cast(original_query as varchar) as original_query,
        case when bugs_fixed > 0 then '+' || bugs_fixed when bugs_fixed < 0 then '−' || -bugs_fixed
            else '0' end as bugs_fixed,
        case when definition_choices > 0 then '+' || definition_choices
            when definition_choices < 0 then '−' || -definition_choices else '0' end as definition_choices,
        case when timing_steps = 0 then 'n/a' when after_close > 0 then '+' || after_close
            when after_close < 0 then '−' || -after_close else '0' end as after_close,
        cast(trusted_at_close as varchar) as trusted_at_close,
        cast(trusted as varchar) as trusted
    from bridge_totals

),

finance as (

    select b.* from (select 1) as one left join bridge_text as b on b.bridge = 'Finance'

),

marketing as (

    select b.* from (select 1) as one left join bridge_text as b on b.bridge = 'Marketing'

),

expected as (

    -- README.md: September's key numbers
    select 'latest' as moment, 'README.md' as document, unnest([
        ['Finance''s query (EHR accounts)', '#' || (select count(*) from {{ ref('baseline_finance_clients') }})],
        ['Marketing''s query (CRM contacts)', '#' || (select count(*) from {{ ref('baseline_marketing_contacts') }})],
        ['1AC: people with a completed initial assessment', '#' || (select first_appointments_completed from month_numbers)],
        ['New clients', '#' || (select new_client_first_appointments from month_numbers)],
        ['Returning clients', '#' || (select returning_client_first_appointments from month_numbers)],
        ['1AB: people with an initial assessment booked', '#' || (select first_appointments_booked from month_numbers)],
        ['Initial assessments still awaiting a status', '#' || (select assessments_awaiting_status from month_numbers)],
        ['1AC as it stood at Finance''s close (Oct 3)', '#' || (
            select trusted_at_close from {{ ref('rpt_monthly_comparison') }}
            where month = date '{{ var("queries_month") }}')]
    ]) as cells

    union all

    -- README.md and docs/reconciliation.md: the summary of both bridges
    select 'latest', d.document, unnest([
        ['Original query', '#' || f.original_query, '#' || m.original_query],
        ['Bugs fixed', '#' || f.bugs_fixed, '#' || m.bugs_fixed],
        ['Definition choices', '#' || f.definition_choices, '#' || m.definition_choices],
        ['Changes after Finance''s close', '#' || f.after_close, '#' || m.after_close],
        ['Trusted number', '#' || f.trusted, '#' || m.trusted]
    ])
    from (values ('README.md'), ('docs/reconciliation.md')) as d (document)
    cross join finance as f
    cross join marketing as m

    union all

    -- docs/note_to_finance_lead.md: Finance's bridge in short
    select 'latest', 'docs/note_to_finance_lead.md', unnest([
        ['Your query, pulled at close on Oct 3', '#' || f.original_query],
        ['Bugs in the query fixed', '#' || f.bugs_fixed],
        ['Trusted number at your close', '#' || f.trusted_at_close],
        ['Changes after your close', '#' || f.after_close],
        ['Trusted number, final', '#' || f.trusted]
    ])
    from finance as f

    union all

    -- docs/reconciliation.md: every step of both bridges
    select 'latest', 'docs/reconciliation.md', [
        cast(step_order as varchar), step, category,
        coalesce('#' || added, ''), coalesce('#' || removed, ''), '#' || count_after
    ]
    from {{ ref('rpt_reconciliation') }}

    union all

    -- docs/definition.md: September's numbers, finally (latest) and at Finance's close
    select b.moment, 'docs/definition.md',
        case b.moment when 'latest' then [k.label, '?', '#' || k.value] else [k.label, '#' || k.value, '?'] end
    from build as b
    cross join (
        select * from (values
            ('1AC', (select first_appointments_completed from month_numbers)),
            ('New clients', (select new_client_first_appointments from month_numbers)),
            ('Returning clients', (select returning_client_first_appointments from month_numbers)),
            ('1AB', (select first_appointments_booked from month_numbers)),
            ('Assessments still awaiting a status', (select assessments_awaiting_status from month_numbers))
        ) as v (label, value)
    ) as k

    union all

    -- docs/definition.md: each option, in its Latest or At close column
    select b.moment, 'docs/definition.md',
        case b.moment
            when 'latest' then [o.option, '#' || o.first_appointments, '?']
            else [o.option, '?', '#' || o.first_appointments]
        end
    from build as b
    cross join {{ ref('rpt_definition_options') }} as o
    where o.report_month = date '{{ var("queries_month") }}'

    union all

    -- docs/definition.md: the three months up to September, at their close, the next close and now
    select 'latest', 'docs/definition.md', [
        strftime(month, '%B %Y'),
        coalesce('#' || trusted_at_close, '?'),
        coalesce('#' || trusted_at_next_close, '?'),
        '#' || trusted_latest
    ]
    from {{ ref('rpt_monthly_comparison') }}
    where month between date '{{ var("queries_month") }}' - interval 2 month and date '{{ var("queries_month") }}'

    union all

    -- README.md: every data problem that can change the number and has happened
    select 'latest', 'README.md', [issue, '#' || format('{:,}', affected), '?']
    from {{ ref('rpt_data_quality') }}
    where can_change_the_number and affected > 0

),

checks as (

    select
        e.document,
        '| ' || array_to_string(list_transform(e.cells, lambda c:
            coalesce(case when starts_with(c, '#') then substr(c, 2) else c end, '(no value in the model)')),
            ' | ') || ' |' as expected_row,
        case when len(list_filter(e.cells, lambda c: c is null)) = 0 then
            '(?m)^\|' || array_to_string(list_transform(e.cells, lambda c:
                case
                    when c = '?' then ' [^|\n]*\|'
                    when c = '' then ' \|'
                    when starts_with(c, '#') then ' (\*\*)?' || regexp_escape(substr(c, 2)) || '(\*\*)?[^|0-9\n]*\|'
                    else ' (\*\*)?' || regexp_escape(c) || '(\*\*)? \|'
                end), '') || '[ \t\r]*$'
        end as pattern
    from expected as e
    inner join build as b on e.moment = b.moment

)

select c.document, c.expected_row, c.pattern
from checks as c
left join documents as d on d.document = c.document
where c.pattern is null
    or d.content is null
    or not regexp_matches(d.content, c.pattern)
