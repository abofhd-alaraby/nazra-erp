#!/usr/bin/env sh
# Runs the two checks that have to run, in order: the gate against the live catalogue, then the
# behavioural suite. Both need a database built from this commit's migrations.
#
#   DB_URL=postgres://... sh supabase/tests/run_expense_decision_checks.sh
#
# Both run in CI: .github/workflows/db-gates.yml runs this script as the "Expense decision
# gate" step, and the workflow's no-skip check fails the run if that step did not succeed.
set -eu
: "${DB_URL:?set DB_URL to the database to check}"
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/expense_decision_gate.sql
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_expense_decision_actor.sql
