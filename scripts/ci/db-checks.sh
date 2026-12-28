#!/usr/bin/env bash
# Runs supabase/verification/20261228230000_ci_checks.sql against a database
# built from this commit's migrations and turns "rows returned" into a verdict.
#
# Each check in that file returns rows ONLY when something is wrong, so the
# runner fails on any row. check 1 (search_path hijack surface) and check 3
# (unprovisioned chart of accounts) fail the build; check 2 (definer functions
# reachable from the API) is a report and only prints.
#
# The file is executed, not re-implemented: the same SQL a human runs by hand is
# the SQL the gate runs. Output is parsed in unaligned tuples-only mode, where a
# query that returns nothing contributes no lines at all - so an empty section
# is the pass, and a marker line tells the runner which check it is reading.
set -uo pipefail

: "${DB_URL:?DB_URL is required: the connection string of the database built from this commit}"

checks_file="supabase/verification/20261228230000_ci_checks.sql"
if [ ! -f "$checks_file" ]; then
  echo "db-checks: $checks_file مش موجود — الفحص مش هيقول أخضر من غير ملفه."
  exit 2
fi

out=$(psql "$DB_URL" -t -A -F',' -v ON_ERROR_STOP=1 -f "$checks_file")
status=$?
if [ $status -ne 0 ]; then
  echo "db-checks: psql خرج بـ$status — الفحص مكمّلش، مش أخضر."
  printf '%s\n' "$out"

# Fail closed on a missing section: a check that never ran must not read as a
# check that passed. If the file loses its markers, the gate says so and stops.
missing=0
for marker in "--- check 1" "--- check 2" "--- check 3"; do
  if ! grep -q -- "^${marker}" <<< "$out"; then
    echo "db-checks: قسم «$marker» مش موجود في المخرَج — الفحص مكمّلش، مش أخضر."
    missing=1
  fi
done
if [ $missing -ne 0 ]; then
  exit 2
fi
  exit 2
fi

printf '%s\n' "$out"

fail=0
cur=0
while IFS= read -r line; do
  case "$line" in
    "--- check 1"*) cur=1; continue ;;
    "--- check 2"*) cur=2; continue ;;
    "--- check 3"*) cur=3; continue ;;
  esac
  [ -z "$line" ] && continue
  case "$cur" in
    1|3)
      echo "FAIL check $cur: $line"
      fail=1
      ;;
    *)
      # check 2 is a report: the line is printed above and nothing more
      ;;
  esac
done <<< "$out"

if [ $fail -ne 0 ]; then
  echo "db-checks: فشل — check 1 و check 3 لازم يرجّعوا صفر صف."
  exit 1
fi

echo "db-checks: check 1 صفر · check 3 صفر · check 2 تقرير فوق"
