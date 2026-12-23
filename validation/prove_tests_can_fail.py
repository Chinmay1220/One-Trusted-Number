"""Prove that every custom test in the project can fail.

A test that can't fail protects nothing. For each custom test this script breaks one thing on purpose,
on a copy, and checks that the test catches it:

  * data tests: a copy of the built database is changed (a row updated, deleted or duplicated, or a
    model rebuilt from a broken version of its SQL) and the test is run against the copy;
  * unit tests and the edge-case tests of the macros: one line of a model or macro is changed in a copy
    of the project, and the test is run there.

A control run first checks that every one of these tests passes, or only warns for a known issue, on an
unchanged copy. A coverage check then makes sure no custom test is left without a break: every singular
test, every dbt_utils test, every test with a warning threshold and every unit test.

The repo is never changed: everything happens under validation/.run/, which git ignores. The copy of the
project is deleted when the script ends; results.json and the copy of the database stay.

Run it after a default `dbt build` (no as_of), from the repo folder, with the project's environment:
    .venv\\Scripts\\python validation\\prove_tests_can_fail.py        (Windows)
    .venv/bin/python validation/prove_tests_can_fail.py               (macOS and Linux)
Options: --list prints the breaks; --only NAME [NAME ...] runs some of them (the control run and the
coverage check are skipped then).
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parent.parent
RUN = ROOT / "validation" / ".run"
PROJECT = RUN / "project"
BUILT_DB = ROOT / "one_trusted_number.duckdb"
# The copy keeps the database's file name: DuckDB names the catalog after the file, and dbt writes that
# name into every view's references, so a copy under another name breaks every view that reads a model.
COPY_DB = RUN / BUILT_DB.name
DBT = Path(sys.executable).parent / ("dbt.exe" if os.name == "nt" else "dbt")


@dataclass
class Break:
    name: str
    what: str
    tests: list
    # SQL run on the copy of the database, one statement per item.
    sql: list = field(default_factory=list)
    # Models whose rows the SQL changes. Views are turned into tables first, with the same rows.
    changes: list = field(default_factory=list)
    # (file, old text, new text) replaced in the copy of the project.
    patches: list = field(default_factory=list)
    # Models rebuilt in the copy of the database after the patches.
    rebuild: list = field(default_factory=list)
    vars: dict = None
    # The status every test in `tests` must end with.
    expect: str = "fail"


def first_row(model, condition="true"):
    """The rowid of the first row of a model that meets a condition."""
    return f"(select min(rowid) from {model} where {condition})"


def one_more(model, flag, test):
    """A known issue grows by one record: the test must fail once its count passes today's."""
    return Break(
        name=f"{test}",
        what=f"one more record with {flag} in {model} than today",
        tests=[test],
        changes=[model],
        sql=[f"update {model} set {flag} = true where rowid = {first_row(model, f'not {flag}')}"],
    )


def duplicate(model, test):
    return Break(
        name=test,
        what=f"a row of {model} appears twice",
        tests=[test],
        changes=[model],
        sql=[f"insert into {model} select * from {model} where rowid = {first_row(model)}"],
    )


def drop_one(model, test):
    return Break(
        name=test,
        what=f"a row of {model} goes missing",
        tests=[test],
        changes=[model],
        sql=[f"delete from {model} where rowid = {first_row(model)}"],
    )


CURRENT_STATE_RULE = """current_version as (

    select * from loaded
    where not is_late_arrival
        and (valid_to is null or valid_to > {{ as_of() }})

)"""

LATEST_ROW_RULE = """current_version as (

    select * from loaded
    qualify row_number() over (partition by appointment_id order by loaded_at desc) = 1

)"""

BREAKS = [
    # Staging: EHR clients
    Break(
        name="phone_lost_silently",
        what="a phone number that doesn't convert becomes null",
        tests=["stg_ehr__clients_every_phone_normalizes"],
        changes=["stg_ehr__clients"],
        sql=["update stg_ehr__clients set phone = null "
             f"where rowid = {first_row('stg_ehr__clients', 'phone_raw is not null')}"],
    ),
    one_more("stg_ehr__clients", "is_archived_at_extract", "stg_ehr__clients_known_issue_archived_at_extract"),
    one_more("stg_ehr__clients", "is_created_after_extract", "stg_ehr__clients_known_issue_created_after_extract"),
    one_more("stg_ehr__clients", "is_timezone_outside_north_america",
             "stg_ehr__clients_known_issue_timezone_outside_north_america"),

    # Staging: EHR appointment versions and types
    Break(
        name="status_without_change_time",
        what="a status with no time it was set",
        tests=["stg_ehr__appointment_versions_status_and_change_time_set_together"],
        changes=["stg_ehr__appointment_versions"],
        sql=["update stg_ehr__appointment_versions set status_changed_at = null "
             f"where rowid = {first_row('stg_ehr__appointment_versions', 'status is not null')}"],
    ),
    one_more("stg_ehr__appointment_versions", "is_loaded_after_extract",
             "stg_ehr__appointment_versions_known_issue_loaded_after_extract"),
    one_more("stg_ehr__appointment_versions", "is_start_offset_outside_us",
             "stg_ehr__appointment_versions_known_issue_start_offset_outside_us"),
    duplicate("stg_ehr__appointment_versions",
              "dbt_utils_unique_combination_of_columns_stg_ehr__appointment_versions_appointment_id__loaded_at"),
    Break(
        name="group_flag_disagrees_with_type",
        what="an appointment's group flag disagrees with its type's",
        tests=["assert_appointment_is_group_matches_type"],
        changes=["stg_ehr__appointment_versions"],
        sql=["update stg_ehr__appointment_versions set is_group = not is_group "
             f"where rowid = {first_row('stg_ehr__appointment_versions')}"],
    ),
    Break(
        name="third_assessment_type",
        what="a third type is marked as an initial assessment",
        tests=["stg_ehr__appointment_types_initial_assessments_are_101_and_102"],
        changes=["stg_ehr__appointment_types"],
        sql=["update stg_ehr__appointment_types set is_initial_assessment = true "
             f"where rowid = {first_row('stg_ehr__appointment_types', 'not is_initial_assessment')}"],
    ),

    # Staging: CRM contact versions
    Break(
        name="external_id_disagrees_with_link",
        what="a contact's external id names another client than its link",
        tests=["stg_crm__contact_versions_external_id_matches_link"],
        changes=["stg_crm__contact_versions"],
        sql=["update stg_crm__contact_versions set external_id = 'ehr_0' "
             f"where rowid = {first_row('stg_crm__contact_versions', 'ehr_client_id is not null')}"],
    ),
    Break(
        name="crm_phone_not_normalized",
        what="a CRM phone number that isn't +1 and 10 digits",
        tests=["stg_crm__contact_versions_phones_are_plus1_and_10_digits"],
        changes=["stg_crm__contact_versions"],
        sql=["update stg_crm__contact_versions set phones = ['555-123-4567'] "
             f"where rowid = {first_row('stg_crm__contact_versions')}"],
    ),
    one_more("stg_crm__contact_versions", "is_created_after_extract",
             "stg_crm__contact_versions_known_issue_created_after_extract"),
    one_more("stg_crm__contact_versions", "has_no_email_or_phone",
             "stg_crm__contact_versions_known_issue_no_email_or_phone"),
    Break(
        name="stg_crm__contact_versions_known_issue_link_to_missing_client",
        what="one more CRM link to an EHR client that doesn't exist",
        tests=["stg_crm__contact_versions_known_issue_link_to_missing_client"],
        changes=["stg_crm__contact_versions"],
        sql=["update stg_crm__contact_versions set ehr_client_id = '0' where rowid = "
             + first_row("stg_crm__contact_versions",
                         "ehr_client_id in (select client_id from stg_ehr__clients)")],
    ),
    duplicate("stg_crm__contact_versions",
              "dbt_utils_unique_combination_of_columns_stg_crm__contact_versions_contact_id__export_name"),

    # Seed: person-match decisions
    Break(
        name="override_pairs_an_account_with_itself",
        what="a match decision pairs an account with itself",
        tests=["person_match_overrides_pair_of_two_accounts"],
        changes=["person_match_overrides"],
        sql=["update person_match_overrides set client_id_b = client_id_a "
             f"where rowid = {first_row('person_match_overrides')}"],
    ),
    duplicate("person_match_overrides",
              "dbt_utils_unique_combination_of_columns_person_match_overrides_client_id_a__client_id_b"),
    Break(
        name="pending_decisions_made",
        what="every pending pair is decided, so the warning must clear",
        tests=["person_match_overrides_pending_decisions"],
        changes=["person_match_overrides"],
        sql=["update person_match_overrides set decision = 'different_people' where decision = 'pending'"],
        expect="pass",
    ),

    # Intermediate: appointment history and current state
    one_more("int_appointments__history", "is_late_arrival", "int_appointments__history_known_issue_late_arrivals"),
    Break(
        name="current_version_without_valid_from",
        what="a version that can be current has no valid_from",
        tests=["int_appointments__history_only_late_arrivals_are_never_current"],
        changes=["int_appointments__history"],
        sql=["update int_appointments__history set valid_from = null "
             f"where rowid = {first_row('int_appointments__history', 'not is_late_arrival')}"],
    ),
    duplicate("int_appointments__history",
              "dbt_utils_unique_combination_of_columns_int_appointments__history_appointment_id__version_number"),
    Break(
        name="start_time_changes_between_versions",
        what="an appointment's start time moves between versions",
        tests=["assert_appointment_details_never_change"],
        changes=["int_appointments__history"],
        sql=["update int_appointments__history set start_at = start_at + interval 1 hour "
             f"where rowid = {first_row('int_appointments__history', 'version_number = 2')}"],
    ),
    Break(
        name="deleted_appointment_restored",
        what="a status set after the deletion loads late: a real restore, not an old snapshot",
        tests=["assert_appointment_late_arrivals_are_old_snapshots"],
        changes=["int_appointments__history"],
        sql=["""update int_appointments__history as h
                set status_changed_at = d.deleted_at + interval 1 hour
                from (
                    select appointment_id, max(deleted_at) as deleted_at
                    from int_appointments__history
                    where version_stage = 'deletion'
                    group by appointment_id
                ) as d
                where d.appointment_id = h.appointment_id
                    and h.rowid = """ + first_row("int_appointments__history",
                                                 "is_late_arrival and version_stage = 'status'")],
    ),
    Break(
        name="late_row_repeats_an_earlier_one",
        what="a late booking row repeats a booking already loaded: a new event, not an old snapshot",
        tests=["assert_appointment_late_arrivals_are_old_snapshots"],
        changes=["int_appointments__history"],
        sql=["insert into int_appointments__history "
             "select * replace (loaded_at - interval 1 second as loaded_at) from int_appointments__history "
             "where rowid = " + first_row("int_appointments__history",
                                          "is_late_arrival and version_stage = 'booking'")],
    ),
    Break(
        name="older_status_loads_last",
        what="a status set before the previous one loads after it",
        tests=["assert_appointment_status_changes_load_in_order"],
        changes=["int_appointments__history"],
        sql=["update int_appointments__history set status_changed_at = status_changed_at - interval 365 day "
             "where rowid = " + first_row(
                 "int_appointments__history as t",
                 "status is not null and not is_late_arrival and exists ("
                 "select 1 from int_appointments__history as p where p.appointment_id = t.appointment_id "
                 "and p.status is not null and not p.is_late_arrival and p.loaded_at < t.loaded_at)")],
    ),
    Break(
        name="latest_row_rule",
        what="the current state is taken from the latest row, as both original queries do",
        tests=["assert_current_appointments_reflect_furthest_stage",
               "current_state_with_every_row_shows_later_statuses",
               "current_state_at_finance_close_uses_only_what_had_loaded"],
        patches=[("models/intermediate/int_appointments__current.sql", CURRENT_STATE_RULE, LATEST_ROW_RULE)],
        rebuild=["int_appointments__current"],
    ),
    Break(
        name="rows_after_as_of_used",
        what="the current state at a cut-off also uses rows loaded after it",
        tests=["current_state_at_finance_close_uses_only_what_had_loaded"],
        patches=[("models/intermediate/int_appointments__current.sql",
                  "    select * from history\n    where loaded_at <= {{ as_of() }}\n",
                  "    select * from history\n    where true\n")],
    ),
    drop_one("int_appointments__current", "assert_every_loaded_appointment_has_a_current_row"),
    Break(
        name="late_arrivals_not_flagged",
        what="late arrivals are no longer recognised",
        tests=["history_late_arrivals_never_become_current"],
        patches=[("models/intermediate/int_appointments__history.sql",
                  "            false\n        ) as is_late_arrival",
                  "            false\n        ) and false as is_late_arrival")],
    ),

    # Intermediate: people and CRM links
    Break(
        name="person_with_four_accounts",
        what="a person is matched to four accounts",
        tests=["int_clients__persons_at_most_three_accounts"],
        changes=["int_clients__persons"],
        sql=["update int_clients__persons set person_account_count = 4 "
             f"where rowid = {first_row('int_clients__persons')}"],
        expect="warn",
    ),
    drop_one("int_clients__persons", "dbt_utils_equal_rowcount_int_clients__persons_ref_stg_ehr__clients_"),
    Break(
        name="pending_pair_merged",
        what="a pair still waiting for a decision ends up as one person",
        tests=["assert_unmerged_pairs_stay_separate_people"],
        changes=["int_clients__persons"],
        sql=["""update int_clients__persons
                set person_id = (
                    select person_id from int_clients__persons
                    where client_id = (select min(client_id_a) from person_match_overrides where decision = 'pending')
                )
                where client_id = (
                    select client_id_b from person_match_overrides
                    where decision = 'pending'
                        and client_id_a = (select min(client_id_a) from person_match_overrides where decision = 'pending')
                )"""],
    ),
    Break(
        name="test_accounts_matched",
        what="test accounts are matched into people like real ones",
        tests=["persons_match_on_name_birth_date_and_a_shared_contact"],
        patches=[("models/intermediate/int_clients__persons.sql",
                  "        and not a.is_test_account\n        and not b.is_test_account\n", "")],
    ),
    Break(
        name="crm_link_without_person",
        what="a link to an existing client carries no person",
        tests=["int_clients__crm_contacts_person_found_with_client"],
        changes=["int_clients__crm_contacts"],
        sql=["update int_clients__crm_contacts set person_id = null "
             f"where rowid = {first_row('int_clients__crm_contacts', 'is_client_found')}"],
    ),
    Break(
        name="int_clients__crm_contacts_known_issue_client_not_found",
        what="one more CRM link to an EHR client that doesn't exist than today",
        tests=["int_clients__crm_contacts_known_issue_client_not_found"],
        changes=["int_clients__crm_contacts"],
        sql=["update int_clients__crm_contacts set is_client_found = false "
             f"where rowid = {first_row('int_clients__crm_contacts', 'is_client_found')}"],
    ),
    one_more("int_clients__crm_contacts", "is_name_mismatch", "int_clients__crm_contacts_known_issue_name_mismatch"),
    Break(
        name="int_clients__crm_contacts_known_issue_several_contacts_per_client",
        what="one more EHR account with two CRM contacts than today",
        tests=["int_clients__crm_contacts_known_issue_several_contacts_per_client"],
        changes=["int_clients__crm_contacts"],
        sql=["update int_clients__crm_contacts set linked_contact_count = 2 "
             f"where rowid = {first_row('int_clients__crm_contacts', 'linked_contact_count = 1')}"],
    ),

    # Marts
    Break(
        name="reason_without_exclusion",
        what="an account gets an exclusion reason but stays in the metrics",
        tests=["dim_clients_excluded_exactly_when_a_reason_is_given"],
        changes=["dim_clients"],
        sql=["update dim_clients set exclusion_reason = 'test account' "
             f"where rowid = {first_row('dim_clients', 'not is_excluded_from_metrics')}"],
    ),
    drop_one("dim_clients", "dbt_utils_equal_rowcount_dim_clients_ref_stg_ehr__clients_"),
    Break(
        name="deletions_after_as_of_known",
        what="an account deleted after the cut-off is treated as deleted at the cut-off",
        tests=["clients_crm_contacts_and_deletions_as_of_close"],
        patches=[("models/marts/dim_clients.sql",
                  "        case when deleted_at <= {{ as_of() }} then deleted_at end as deleted_at",
                  "        deleted_at")],
    ),
    Break(
        name="deleted_visit_counts_as_completed",
        what="a deleted appointment marked Occurred counts as completed, as in Marketing's query",
        tests=["fct_appointments_completed_means_occurred_and_not_deleted"],
        changes=["fct_appointments"],
        sql=["update fct_appointments set is_completed = true "
             f"where rowid = {first_row('fct_appointments', 'is_deleted and status = ' + chr(39) + 'Occurred' + chr(39))}"],
    ),
    drop_one("fct_appointments", "dbt_utils_equal_rowcount_fct_appointments_ref_int_appointments__current_"),
    drop_one("fct_initial_assessments", "assert_initial_assessments_cover_every_assessment"),
    Break(
        name="completed_but_not_booked",
        what="an assessment counts as completed but not as booked",
        tests=["fct_initial_assessments_completed_counts_as_booked"],
        changes=["fct_initial_assessments"],
        sql=["update fct_initial_assessments set counts_toward_1ab = false "
             f"where rowid = {first_row('fct_initial_assessments', 'counts_toward_1ac')}"],
    ),
    Break(
        name="counted_with_a_reason",
        what="an assessment counts toward 1AC although it has a reason not to",
        tests=["fct_initial_assessments_counted_exactly_when_no_reason"],
        changes=["fct_initial_assessments"],
        sql=["update fct_initial_assessments set excluded_from_1ac_reason = 'not completed' "
             f"where rowid = {first_row('fct_initial_assessments', 'counts_toward_1ac')}"],
    ),
    one_more("fct_initial_assessments", "is_awaiting_status", "fct_initial_assessments_known_issue_awaiting_status"),
    Break(
        name="new_client_ignores_earlier_visits",
        what="a type 101 assessment counts as a new client even after an earlier visit",
        tests=["initial_assessments_count_and_new_client_rules"],
        patches=[("models/marts/fct_initial_assessments.sql",
                  "    not is_returning_client_assessment and not has_earlier_completed_visit as is_new_client,",
                  "    not is_returning_client_assessment as is_new_client,")],
    ),
    Break(
        name="more_new_clients_than_completed",
        what="a month has more new clients than completed assessments",
        tests=["first_appointments_monthly_new_clients_within_completed"],
        changes=["first_appointments_monthly"],
        sql=["update first_appointments_monthly set new_client_first_appointments = first_appointments_completed + 1 "
             "where month = date '2026-09-01'"],
    ),
    Break(
        name="assessments_counted_not_people",
        what="1AC counts assessments instead of people",
        tests=["monthly_counts_people_once_on_the_right_dates"],
        patches=[("models/marts/first_appointments_monthly.sql",
                  "        count(distinct person_id) filter (where counts_toward_1ac) as first_appointments_completed,",
                  "        count(*) filter (where counts_toward_1ac) as first_appointments_completed,")],
    ),

    # Reports
    duplicate("rpt_definition_options",
              "dbt_utils_unique_combination_of_columns_rpt_definition_options_decision_order__option_order"),
    Break(
        name="recommended_option_drifts",
        what="the recommended option no longer gives the mart's number",
        tests=["assert_definition_options_match_monthly_mart"],
        changes=["rpt_definition_options"],
        sql=["update rpt_definition_options set first_appointments = first_appointments + 1 "
             f"where rowid = {first_row('rpt_definition_options', 'is_recommended')}"],
    ),
    duplicate("rpt_reconciliation_steps",
              "dbt_utils_unique_combination_of_columns_rpt_reconciliation_steps_bridge__step_order"),
    duplicate("rpt_reconciliation_populations",
              "dbt_utils_unique_combination_of_columns_rpt_reconciliation_populations_bridge__step_order__member_id"),
    duplicate("rpt_reconciliation_changes",
              "dbt_utils_unique_combination_of_columns_rpt_reconciliation_changes_bridge__step_order__person_id"),
    duplicate("rpt_reconciliation", "dbt_utils_unique_combination_of_columns_rpt_reconciliation_bridge__step_order"),
    Break(
        name="change_of_zero_recorded",
        what="the list of changes records a change of zero",
        tests=["rpt_reconciliation_changes_only_real_changes"],
        changes=["rpt_reconciliation_changes"],
        sql=["insert into rpt_reconciliation_changes select * replace (0 as change) "
             f"from rpt_reconciliation_changes where rowid = {first_row('rpt_reconciliation_changes')}"],
    ),
    Break(
        name="bridge_loses_a_starting_client",
        what="Finance's bridge starts without one of the clients its query counts",
        tests=["assert_reconciliation_bridges_hold"],
        changes=["rpt_reconciliation_populations"],
        sql=["delete from rpt_reconciliation_populations where rowid = "
             + first_row("rpt_reconciliation_populations", "bridge = 'Finance' and step_order = 0")],
    ),
    drop_one("baseline_finance_clients", "assert_baselines_reproduce_original_queries"),
    Break(
        name="close_numbers_known_apart",
        what="a month has Finance's number at the close but not the trusted one",
        tests=["rpt_monthly_comparison_close_numbers_known_together"],
        changes=["rpt_monthly_comparison"],
        sql=["update rpt_monthly_comparison set trusted_at_close = null where month = date '2026-09-01'"],
    ),
    Break(
        name="final_month_without_next_close_number",
        what="a final month has no number at the next close",
        tests=["rpt_monthly_comparison_final_months_have_next_close_number"],
        changes=["rpt_monthly_comparison"],
        sql=["update rpt_monthly_comparison set trusted_at_next_close = null "
             f"where rowid = {first_row('rpt_monthly_comparison', 'is_final')}"],
    ),
    one_more("rpt_monthly_comparison", "is_sharp_drop", "rpt_monthly_comparison_known_issue_sharp_drops"),
    Break(
        name="past_month_drifts_from_mart",
        what="a month other than September no longer matches the mart",
        tests=["assert_monthly_comparison_agrees_with_models"],
        changes=["rpt_monthly_comparison"],
        sql=["update rpt_monthly_comparison set trusted_latest = trusted_latest + 1 where month = date '2025-03-01'"],
    ),
    Break(
        name="finance_logic_drifts_from_query",
        what="Finance's logic for September no longer gives what the original query counts",
        tests=["assert_monthly_comparison_agrees_with_models"],
        changes=["rpt_monthly_comparison"],
        sql=["update rpt_monthly_comparison set finance_query_logic = finance_query_logic + 1 "
             "where month = date '2026-09-01'"],
    ),
    Break(
        name="warning_left_unexplained",
        what="a test that can warn is no longer named in the data-quality report",
        tests=["assert_data_quality_report_covers_known_issue_tests"],
        changes=["rpt_data_quality"],
        sql=["update rpt_data_quality set watched_by_tests = null "
             f"where rowid = {first_row('rpt_data_quality', 'watched_by_tests is not null')}"],
    ),

    # Snapshots: their tables are in the main_snapshots schema
    Break(
        name="snapshot_client_version_ends_as_it_starts",
        what="a version of an account in snp_ehr_clients ends at the moment it starts",
        tests=["snp_ehr_clients_versions_end_after_they_start"],
        sql=["update main_snapshots.snp_ehr_clients set dbt_valid_to = dbt_valid_from "
             f"where rowid = {first_row('main_snapshots.snp_ehr_clients')}"],
    ),
    Break(
        name="snapshot_type_version_ends_as_it_starts",
        what="a version of a type in snp_ehr_appointment_types ends at the moment it starts",
        tests=["snp_ehr_appointment_types_versions_end_after_they_start"],
        sql=["update main_snapshots.snp_ehr_appointment_types set dbt_valid_to = dbt_valid_from "
             f"where rowid = {first_row('main_snapshots.snp_ehr_appointment_types')}"],
    ),
    Break(
        name="snapshot_month_version_ends_as_it_starts",
        what="a version of a month in snp_first_appointments_monthly ends at the moment it starts",
        tests=["snp_first_appointments_monthly_versions_end_after_they_start"],
        sql=["update main_snapshots.snp_first_appointments_monthly set dbt_valid_to = dbt_valid_from "
             f"where rowid = {first_row('main_snapshots.snp_first_appointments_monthly')}"],
    ),
    Break(
        name="snapshot_account_current_twice",
        what="an account has two current versions in snp_ehr_clients",
        tests=["snp_ehr_clients_one_current_version_per_account"],
        sql=["insert into main_snapshots.snp_ehr_clients select * replace (dbt_scd_id || '-copy' as dbt_scd_id) "
             f"from main_snapshots.snp_ehr_clients where rowid = {first_row('main_snapshots.snp_ehr_clients')}"],
    ),
    Break(
        name="snapshot_type_current_twice",
        what="a type has two current versions in snp_ehr_appointment_types",
        tests=["snp_ehr_appointment_types_one_current_version_per_type"],
        sql=["insert into main_snapshots.snp_ehr_appointment_types "
             "select * replace (dbt_scd_id || '-copy' as dbt_scd_id) from main_snapshots.snp_ehr_appointment_types "
             f"where rowid = {first_row('main_snapshots.snp_ehr_appointment_types')}"],
    ),
    Break(
        name="snapshot_month_current_twice",
        what="a month has two current versions in snp_first_appointments_monthly",
        tests=["snp_first_appointments_monthly_one_current_version_per_month"],
        sql=["insert into main_snapshots.snp_first_appointments_monthly "
             "select * replace (dbt_scd_id || '-copy' as dbt_scd_id) from main_snapshots.snp_first_appointments_monthly "
             f"where rowid = {first_row('main_snapshots.snp_first_appointments_monthly')}"],
    ),
    Break(
        name="snapshot_account_out_of_step",
        what="an account's current version in snp_ehr_clients no longer matches the delivered file",
        tests=["assert_snapshots_match_the_latest_delivery"],
        sql=["update main_snapshots.snp_ehr_clients set timezone = 'Europe/Paris' "
             f"where rowid = {first_row('main_snapshots.snp_ehr_clients')}"],
    ),
    Break(
        name="snapshot_account_missing",
        what="an account in the delivered file has no version in snp_ehr_clients",
        tests=["assert_snapshots_match_the_latest_delivery"],
        sql=[f"delete from main_snapshots.snp_ehr_clients where rowid = {first_row('main_snapshots.snp_ehr_clients')}"],
    ),
    Break(
        name="snapshot_dropped_account_still_current",
        what="an account no longer in the delivered file is still current in snp_ehr_clients, not marked deleted",
        tests=["assert_snapshots_match_the_latest_delivery"],
        sql=["insert into main_snapshots.snp_ehr_clients "
             "select * replace ('00000001' as id, dbt_scd_id || '-gone' as dbt_scd_id) from main_snapshots.snp_ehr_clients "
             f"where rowid = {first_row('main_snapshots.snp_ehr_clients')}"],
    ),
    Break(
        name="snapshot_type_out_of_step",
        what="a type's current version in snp_ehr_appointment_types no longer matches the delivered file",
        tests=["assert_snapshots_match_the_latest_delivery"],
        sql=["update main_snapshots.snp_ehr_appointment_types set name = name || ' (old)' "
             f"where rowid = {first_row('main_snapshots.snp_ehr_appointment_types')}"],
    ),
    Break(
        name="snapshot_month_out_of_step",
        what="September's current version in snp_first_appointments_monthly no longer matches the monthly mart",
        tests=["assert_snapshots_match_the_latest_delivery"],
        sql=["update main_snapshots.snp_first_appointments_monthly "
             "set first_appointments_completed = first_appointments_completed + 1 "
             "where month = date '2026-09-01' and dbt_valid_to is null"],
    ),

    # Write-ups: README.md and docs/ are copied with the project, so a patch changes the copy only
    Break(
        name="write_up_number_stale",
        what="the README's table of key numbers shows 21 returning clients instead of 20",
        tests=["assert_write_ups_quote_the_models"],
        patches=[("README.md", "| Returning clients | 20 |", "| Returning clients | 21 |")],
    ),
    Break(
        name="model_moves_under_write_ups",
        what="September's 1AB in the monthly table moves by one, and the documents still quote the old number",
        tests=["assert_write_ups_quote_the_models"],
        changes=["first_appointments_monthly"],
        sql=["update first_appointments_monthly set first_appointments_booked = first_appointments_booked + 1 "
             "where month = date '2026-09-01'"],
    ),
    Break(
        name="write_up_stale_at_close",
        what="docs/definition.md shows 357 new clients at Finance's close instead of 356 (built at the close)",
        tests=["assert_write_ups_quote_the_models"],
        patches=[("docs/definition.md", "| New clients | 356 | 374 |", "| New clients | 357 | 374 |")],
        rebuild=["+first_appointments_monthly", "+rpt_definition_options"],
        vars={"as_of": "2026-10-03 12:00:00+00"},
    ),

    # Macros
    Break(
        name="dates_in_session_timezone",
        what="report dates are cast straight from the instant, so they follow the session's timezone",
        tests=["assert_report_dates_use_new_york_time"],
        patches=[("macros/timestamps.sql",
                  "    cast(timezone('{{ var(\"report_tz\") }}', {{ column }}) as date)",
                  "    cast({{ column }} as date)")],
    ),
    Break(
        name="dates_in_utc",
        what="the reporting timezone is set to UTC instead of New York",
        tests=["assert_report_dates_use_new_york_time"],
        vars={"report_tz": "UTC"},
    ),
    Break(
        name="extension_in_capitals_kept",
        what="an extension written in capitals (EXT.3) stays in the phone number",
        tests=["assert_phone_numbers_normalize"],
        patches=[("macros/phones.sql", r"'(?i)\s*ext\.?\s*[0-9]+\s*$'", r"'\s*ext\.?\s*[0-9]+\s*$'")],
    ),
]


def run_dbt(*args, vars=None):
    # A run that stops early leaves the previous run's results behind: never read those.
    (PROJECT / "target" / "run_results.json").unlink(missing_ok=True)
    command = [str(DBT), *args, "--no-use-colors", "--project-dir", str(PROJECT), "--profiles-dir", str(RUN)]
    if vars:
        command += ["--vars", json.dumps(vars)]
    return subprocess.run(command, cwd=PROJECT, capture_output=True, text=True, encoding="utf-8",
                          errors="replace", env={**os.environ, "PYTHONIOENCODING": "utf-8"})


def remove_tree(path):
    """Delete a folder and everything in it. In a repo that sits in a deep folder, dbt writes some compiled
    tests in the copy at paths over Windows' 260-character limit. dbt can do that, but Python's usual
    delete can't remove them unless Windows has long paths enabled, so go through the extended-length
    form of the path, which has no such limit."""
    if not path.exists():
        return
    target = str(path.resolve())
    if os.name == "nt" and not target.startswith("\\\\?\\"):
        if target.startswith("\\\\"):
            # A network path, \\server\share\..., takes the form \\?\UNC\server\share\....
            target = "\\\\?\\UNC\\" + target[2:]
        else:
            target = "\\\\?\\" + target
    shutil.rmtree(target)


def prepare():
    if not BUILT_DB.exists():
        sys.exit("No database found: run dbt build first.")
    with duckdb.connect(str(BUILT_DB), read_only=True) as con:
        as_of = con.execute("select max(as_of) from first_appointments_monthly").fetchone()[0]
    if as_of is not None:
        sys.exit(f"The database was built with as_of {as_of}: run a default dbt build first.")
    remove_tree(RUN)
    shutil.copytree(ROOT, PROJECT, ignore=shutil.ignore_patterns(
        ".git", ".venv", "target", "logs", "validation", "*.duckdb", "*.duckdb.wal", "*.duckdb.tmp",
        "__pycache__", ".user.yml"))
    (RUN / "profiles.yml").write_text(
        "one_trusted_number:\n"
        "  target: copy\n"
        "  outputs:\n"
        "    copy:\n"
        "      type: duckdb\n"
        f"      path: {COPY_DB.as_posix()}\n"
        "      threads: 4\n"
        "      settings:\n"
        "        TimeZone: UTC\n", encoding="utf-8")
    # The staging views read the files by relative path (data/...), so work from the project copy.
    os.chdir(PROJECT)
    result = run_dbt("parse")
    if result.returncode != 0:
        sys.exit("dbt parse failed:\n" + result.stdout[-3000:])
    return json.loads((PROJECT / "target" / "manifest.json").read_text(encoding="utf-8"))


def test_ids(manifest):
    """Every test's name, mapped to its unique id."""
    ids = {node["name"]: uid for uid, node in manifest["nodes"].items() if node["resource_type"] == "test"}
    ids.update({test["name"]: uid for uid, test in manifest.get("unit_tests", {}).items()})
    return ids


def custom_tests(manifest):
    """Tests written for this project: singular tests, dbt_utils tests, tests with a warning threshold or
    a warn severity, and unit tests. dbt's own not_null, unique, accepted_values and relationships tests
    with default settings are left to dbt."""
    names = set()
    for node in manifest["nodes"].values():
        if node["resource_type"] != "test":
            continue
        metadata = node.get("test_metadata")
        config = node["config"]
        if (not metadata or metadata.get("namespace") == "dbt_utils"
                or str(config.get("severity")).lower() == "warn"
                or config.get("warn_if") != config.get("error_if")):
            names.add(node["name"])
    names.update(test["name"] for test in manifest.get("unit_tests", {}).values())
    return names


def fresh_copy():
    for path in (COPY_DB, COPY_DB.with_name(COPY_DB.name + ".wal")):
        if path.exists():
            path.unlink()
    shutil.copyfile(BUILT_DB, COPY_DB)
    wal = BUILT_DB.with_name(BUILT_DB.name + ".wal")
    if wal.exists():
        shutil.copyfile(wal, COPY_DB.with_name(COPY_DB.name + ".wal"))


def change_rows(brk):
    with duckdb.connect(str(COPY_DB)) as con:
        con.execute("set TimeZone = 'UTC'")
        for model in brk.changes:
            kind = con.execute(
                "select table_type from information_schema.tables where table_schema = 'main' and table_name = ?",
                [model]).fetchone()
            if kind is None:
                raise RuntimeError(f"{model} not found in the database")
            if kind[0] == "VIEW":
                con.execute(f"create table {model}__rows as select * from {model}")
                con.execute(f"drop view {model}")
                con.execute(f"alter table {model}__rows rename to {model}")
        for statement in brk.sql:
            con.execute(statement)


def apply_patches(brk):
    for path, old, new in brk.patches:
        file = PROJECT / path
        text = file.read_bytes().decode("utf-8")
        if "\r\n" in text:  # checked out with Windows line endings
            old, new = old.replace("\n", "\r\n"), new.replace("\n", "\r\n")
        if text.count(old) != 1:
            raise RuntimeError(f"the text to change in {path} wasn't found exactly once")
        file.write_bytes(text.replace(old, new).encode("utf-8"))


def restore_patches(brk):
    for path, _, _ in brk.patches:
        shutil.copyfile(ROOT / path, PROJECT / path)


def statuses(tests, ids, vars=None):
    """Run the tests on the copy and return each one's status."""
    result = run_dbt("test", "--select", *tests, vars=vars)
    run_results = PROJECT / "target" / "run_results.json"
    by_id = {}
    if run_results.exists():
        by_id = {r["unique_id"]: r["status"] for r in json.loads(run_results.read_text(encoding="utf-8"))["results"]}
    found = {test: by_id.get(ids.get(test), "not run") for test in tests}
    return found, result


def run_break(brk, ids):
    fresh_copy()
    try:
        change_rows(brk)
        apply_patches(brk)
        if brk.rebuild:
            built = run_dbt("run", "--select", *brk.rebuild, vars=brk.vars)
            if built.returncode != 0:
                return {test: "rebuild failed" for test in brk.tests}
        found, _ = statuses(brk.tests, ids, brk.vars)
        return found
    except Exception as error:  # a break that can't be applied counts as not caught
        return {test: f"break failed: {error}" for test in brk.tests}
    finally:
        restore_patches(brk)


def main():
    sys.stdout.reconfigure(line_buffering=True)  # show progress as it happens, even when redirected
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--list", action="store_true", help="print the breaks and exit")
    parser.add_argument("--only", nargs="+", metavar="NAME", help="run only these breaks")
    args = parser.parse_args()

    names = [brk.name for brk in BREAKS]
    duplicates = {name for name in names if names.count(name) > 1}
    if duplicates:
        sys.exit(f"Break names must be unique: {sorted(duplicates)}")
    if args.list:
        for brk in BREAKS:
            print(f"{brk.name}\n    {brk.what}\n    caught by: {', '.join(brk.tests)} ({brk.expect})")
        return
    breaks = [brk for brk in BREAKS if not args.only or brk.name in args.only]
    unknown = set(args.only or []) - set(names)
    if unknown:
        sys.exit(f"Unknown breaks: {sorted(unknown)}")

    manifest = prepare()
    try:
        run_checks(manifest, breaks, args.only)
    finally:
        # Leave no copy of the project behind: dbt can write paths in it that are too long for Windows'
        # usual tools to delete. Step out of the copy first, since a folder in use can't be deleted.
        os.chdir(ROOT)
        remove_tree(PROJECT)


def run_checks(manifest, breaks, only):
    """The control run, the coverage check and the breaks."""
    ids = test_ids(manifest)
    problems = []

    named = sorted({test for brk in BREAKS for test in brk.tests})
    missing = [test for test in named if test not in ids]
    if missing:
        sys.exit(f"Tests named in the breaks but not in the project: {missing}")

    if not only:
        print("Control run on an unchanged copy...")
        fresh_copy()
        found, _ = statuses(named, ids)
        for test, status in sorted(found.items()):
            if status not in ("pass", "warn"):
                problems.append(f"control: {test} ended {status} on the unchanged copy")
        print(f"  {sum(s == 'pass' for s in found.values())} pass, "
              f"{sum(s == 'warn' for s in found.values())} warn (known issues), "
              f"{sum(s not in ('pass', 'warn') for s in found.values())} other")

        uncovered = sorted(custom_tests(manifest) - set(named))
        for test in uncovered:
            problems.append(f"coverage: no break for {test}")
        print(f"Coverage: {len(custom_tests(manifest))} custom tests, {len(uncovered)} without a break")

    results = []
    for number, brk in enumerate(breaks, 1):
        found = run_break(brk, ids)
        caught = all(status == brk.expect for status in found.values())
        results.append({"break": brk.name, "what": brk.what, "expect": brk.expect, "results": found,
                        "caught": caught})
        mark = "caught" if caught else "NOT CAUGHT"
        print(f"[{number}/{len(breaks)}] {mark}: {brk.name} - {brk.what}")
        for test, status in found.items():
            print(f"      {test}: {status}")
        if not caught:
            problems.append(f"break {brk.name}: expected {brk.expect}, got {found}")

    (RUN / "results.json").write_text(json.dumps(results, indent=2), encoding="utf-8")
    print(f"\n{sum(r['caught'] for r in results)} of {len(results)} breaks caught.")
    if problems:
        print("Problems:")
        for problem in problems:
            print(f"  {problem}")
        sys.exit(1)
    print("Every custom test can fail." if not only else "All selected breaks caught.")


if __name__ == "__main__":
    main()
