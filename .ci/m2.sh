#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
echo "########## H02/H05 measurements ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/m2.sql
echo "########## H03 acceptance (the fixed shipped file) ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql
