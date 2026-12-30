#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
echo "########## behaviour: is_platform_owner + limits ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/m9.sql
echo "########## acceptance file ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql
echo "########## is_platform_admin definition (before/after H03) ##########"
psql "$DB_URL" -At -c "select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='is_platform_admin'"
psql "$DB_URL" -At -c "select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='is_platform_owner'" 2>/dev/null || echo "is_platform_owner: not present"
echo "########## ordering: does anything call check_financial_limit between the two migrations? ##########"
grep -rn "check_financial_limit" supabase/migrations/*.sql | grep -v "create or replace function" | grep -v "revoke\|grant" | head -10
echo "########## user_limit_overrides columns ##########"
psql "$DB_URL" -At -c "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='user_limit_overrides'"
