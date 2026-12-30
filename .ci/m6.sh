#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
echo "########## fixtures ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/fixtures.sql
echo "########## H03 acceptance file (21 checks) ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql
