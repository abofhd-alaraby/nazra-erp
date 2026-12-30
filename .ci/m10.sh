#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
H03=supabase/migrations/20261230050000_h03_platform_owner_acting_tenant.sql
RB=supabase/rollbacks/20261230050000_h03_platform_owner_acting_tenant_rollback.sql

echo "########## (7) ordering on a clean build ##########"
ls supabase/migrations/*.sql | tail -5
echo "migrations total: $(ls supabase/migrations/*.sql | wc -l)"

echo "########## PHASE 1: build WITHOUT H03 ##########"
mv "$H03" /tmp/H03.keep
npx --yes supabase@2 db reset --yes > /tmp/r1.log 2>&1 || { echo "RESET1 FAILED"; tail -20 /tmp/r1.log; }
psql "$DB_URL" -f .ci/dump.sql > /tmp/base.fns 2>&1
echo "phase1 is_platform_admin: $(grep -A200 'is_platform_admin' /tmp/base.fns | md5sum | cut -c1-32)"
mv /tmp/H03.keep "$H03"

echo "########## PHASE 2: build WITH H03 (all migrations, in order) ##########"
npx --yes supabase@2 db reset --yes > /tmp/r2.log 2>&1; RC=$?
echo "reset exit=$RC  failures: $(grep -ci 'error' /tmp/r2.log)"
grep -i 'error' /tmp/r2.log | head -5
psql "$DB_URL" -f .ci/dump.sql > /tmp/live.fns 2>&1
echo "phase2 is_platform_admin md5: $(psql "$DB_URL" -At -c "select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='is_platform_admin'")"
echo "phase1 is_platform_admin md5: $(grep -A400 '=== is_platform_admin' /tmp/base.fns | awk '/CREATE OR REPLACE FUNCTION/{f=1} f{print} /^\$function\$;?$/{if(f)exit}' | md5sum | cut -c1-32)"

echo "########## (3) schema drift + limits ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/m10.sql

echo "########## (2) acceptance file ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql

echo "########## (4) concurrency: shipped script ##########"
DATABASE_URL="$DB_URL" bash supabase/tests/h02_provision_concurrency.sh; echo "concurrency exit=$?"

echo "########## (5) rollback inside one transaction ##########"
DATA_BEFORE=$(psql "$DB_URL" -At -c "select (select count(*) from public.tenants)||'/'||(select count(*) from public.user_limit_overrides)")
psql "$DB_URL" -q -c 'begin' -f "$RB" -f .ci/dump.sql -c 'rollback' > /tmp/rb.fns 2>&1
echo "rollback exit=$?"
DATA_AFTER=$(psql "$DB_URL" -At -c "select (select count(*) from public.tenants)||'/'||(select count(*) from public.user_limit_overrides)")
echo "data rows tenants/overrides: $DATA_BEFORE -> $DATA_AFTER"
echo "--- definitions after rollback vs build without H03 ---"
diff <(grep -v '^=== ' /tmp/base.fns) <(grep -v '^=== ' /tmp/rb.fns) > /tmp/rb.diff 2>&1
if [ -s /tmp/rb.diff ]; then echo "DIFFERS:"; head -30 /tmp/rb.diff; else echo "IDENTICAL"; fi
echo "--- objects the rollback does NOT remove ---"
psql "$DB_URL" -At -c "select 'table platform_tenant_sessions: '||count(*) from information_schema.tables where table_schema='public' and table_name='platform_tenant_sessions'"
psql "$DB_URL" -At -c "select 'column tenants.archived_at: '||count(*) from information_schema.columns where table_schema='public' and table_name='tenants' and column_name='archived_at'"
psql "$DB_URL" -At -c "select 'fn platform_archive_tenant: '||count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='platform_archive_tenant'"

echo "########## (8) four rollback files, each on a fresh build ##########"
for rb in supabase/rollbacks/20261230030000_h02_platform_provision_for_owner_rollback.sql supabase/rollbacks/20261230045000_h03b_user_limit_overrides_suspended_at_rollback.sql supabase/rollbacks/20261230050000_h03_platform_owner_acting_tenant_rollback.sql supabase/rollbacks/20261230055000_h03c_platform_policies_definer_rollback.sql; do
  npx --yes supabase@2 db reset --yes > /tmp/rb_reset.log 2>&1
  out=$(psql "$DB_URL" -v ON_ERROR_STOP=0 -f "$rb" 2>&1)
  first=$(echo "$out" | grep -iE "ROLLBACK_BLOCKED|ERROR" | head -2 | tr '\n' ' | ')
  if [ -z "$first" ]; then echo "RB $rb => APPLIED (commit)"; else echo "RB $rb => REFUSED: $first"; fi
done

echo "########## (8b) forced paths ##########"
npx --yes supabase@2 db reset --yes > /tmp/rb_reset2.log 2>&1
echo "--- H03c forced:"
psql "$DB_URL" -v ON_ERROR_STOP=0 -c "set local app.force_h03c_rollback='yes'" -f supabase/rollbacks/20261230055000_h03c_platform_policies_definer_rollback.sql 2>&1 | grep -iE "ROLLBACK_BLOCKED|ERROR|COMMIT" | head -2
echo "--- H03 with force_audit_column_drop (H02 still installed → must still refuse):"
psql "$DB_URL" -v ON_ERROR_STOP=0 -c "set local app.force_audit_column_drop='yes'" -f supabase/rollbacks/20261230050000_h03_platform_owner_acting_tenant_rollback.sql 2>&1 | grep -iE "ROLLBACK_BLOCKED|ERROR|COMMIT" | head -2

echo "########## (6) deterministic picks under duplicates ##########"
psql "$DB_URL" -At -c "select 'role_limits rows: '||count(*) from public.role_limits" 2>&1 | head -2
psql "$DB_URL" -At -c "select 'user_roles rows: '||count(*) from public.user_roles" 2>&1 | head -2
