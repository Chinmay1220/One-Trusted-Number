-- Every test that can warn instead of failing (severity warn, or a warning threshold below its error
-- threshold) is named in rpt_data_quality, and every test the report names exists. So every warning in
-- a build is explained in the report. Returns one row per problem.

{% set warning_tests = [] %}
{% set all_tests = [] %}
{% if execute %}
    {% for node in graph.nodes.values() if node.resource_type == 'test' %}
        {% do all_tests.append(node.name) %}
        {% if (node.config.severity | lower) == 'warn' or node.config.warn_if != node.config.error_if %}
            {% do warning_tests.append(node.name) %}
        {% endif %}
    {% endfor %}
{% endif %}

with named_in_report as (

    select distinct trim(unnest(string_split(watched_by_tests, ','))) as test_name
    from {{ ref('rpt_data_quality') }}
    where watched_by_tests is not null

),

warning_tests as (

    select unnest(cast([
        {% for name in warning_tests %}'{{ name }}'{% if not loop.last %}, {% endif %}{% endfor %}
    ] as varchar[])) as test_name

),

project_tests as (

    select unnest(cast([
        {% for name in all_tests %}'{{ name }}'{% if not loop.last %}, {% endif %}{% endfor %}
    ] as varchar[])) as test_name

)

select 'test that can warn isn''t named in rpt_data_quality' as problem, w.test_name as detail
from warning_tests as w
where w.test_name not in (select test_name from named_in_report)

union all

select 'rpt_data_quality names a test that doesn''t exist', r.test_name
from named_in_report as r
where r.test_name not in (select test_name from project_tests)

union all

select 'no test that can warn found in the project', null
where not exists (select 1 from warning_tests)
