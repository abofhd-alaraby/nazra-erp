#!/usr/bin/env bash
# TEMPORARY measurement harness — removed with the TMP workflow.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
if [ -z "$DB_URL" ]; then echo "no DB_URL"; exit 2; fi
H03=supabase/migrations/20261230050000_h03_platform_owner_acting_tenant.sql
FNS="'get_current_tenant','has_role','has_any_role','check_financial_limit','is_admin_equivalent_custom_role','guard_tenant_write','platform_tenants_overview'"

snap() {
  local out="$1"
  psql "$DB_URL" -At -F'|' -c "select p.proname||'('||pg_get_function_identity_arguments(p.oid)||')|'||md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ($FNS) order by 1" > "$out.fns"
  { echo "fk_refs_tenants=$(psql "$DB_URL" -At -c "select count(*) from pg_constraint where contype='f' and confrelid='public.tenants'::regclass")"
    echo "fk_cascade_tenants=$(psql "$DB_URL" -At -c "select count(*) from pg_constraint where contype='f' and confrelid='public.tenants'::regclass and confdeltype='c'")"
    echo "tenant_id_columns=$(psql "$DB_URL" -At -c "select count(*) from information_schema.columns where table_schema='public' and column_name='tenant_id'")"
    echo "public_tables=$(psql "$DB_URL" -At -c "select count(*) from information_schema.tables where table_schema='public' and table_type='BASE TABLE'")"
  } > "$out.counts"
}

echo "########## PHASE 1: build WITHOUT H03 ##########"
mv "$H03" /tmp/H03.keep
npx --yes supabase@2 db reset --yes > /tmp/reset1.log 2>&1 || { echo "RESET1 FAILED"; tail -30 /tmp/reset1.log; }
snap /tmp/before
mv /tmp/H03.keep "$H03"

echo "########## PHASE 2: build WITH H03 ##########"
npx --yes supabase@2 db reset --yes > /tmp/reset2.log 2>&1 || { echo "RESET2 FAILED"; tail -40 /tmp/reset2.log; }
snap /tmp/after

echo "########## DIFF: functions before vs after ##########"
paste -d'|' <(cut -d'|' -f1,2 /tmp/before.fns) <(cut -d'|' -f1,2 /tmp/after.fns) | awk -F'|' '
  { if ($1!=$3) printf "  ADDED/REMOVED: %s vs %s\n", $1, $3;
    else if ($2!=$4) { print "  CHANGED: " $1; c++ }
    else { print "  unchanged: " $1; u++ } }
  END { printf "  => changed=%d unchanged=%d\n", c+0, u+0 }'
echo "########## DIFF: counts before vs after ##########"
paste -d' ' /tmp/before.counts /tmp/after.counts | awk '{print "  "$1"  ->  "$2}'
echo "########## guard_tenant_write body identical? ##########"
grep -c "guard_tenant_write" /tmp/before.fns /tmp/after.fns
diff <(grep guard_tenant_write /tmp/before.fns) <(grep guard_tenant_write /tmp/after.fns) > /dev/null && echo "  guard_tenant_write: IDENTICAL" || echo "  guard_tenant_write: CHANGED"

echo "########## H02 measurements ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/h02-measure.sql
echo "########## H03 acceptance file (as shipped) ##########"
echo "--- shipped file, as delivered ---"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql
echo "--- patched copy (grant on _res added), so the table is readable ---"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/h03-acceptance-fixed.sql
echo "########## H03 extra: real path, overview, delete preview, grants ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/h03-extra.sql
