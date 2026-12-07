#!/usr/bin/env bash
# Acceptance tests for 20261207200000_invoice_approval_permission_and_self_approval_log.sql
#
#   DB_URL="postgres://postgres:...@localhost:5432/nazra_test" bash supabase/tests/invoice_approval_permission/run.sh
#
# Refuses to run against a hosted Supabase project: these tests write rows and replace functions.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
MIG="$ROOT/supabase/migrations/20261207200000_invoice_approval_permission_and_self_approval_log.sql"
RB="$ROOT/supabase/rollbacks/20261207200000_invoice_approval_permission_and_self_approval_log.rollback.sql"
PERMS="$ROOT/supabase/migrations/20261204075100_missing_objects_functions_triggers.sql"
PSQL="${PSQL:-psql}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

: "${DB_URL:?set DB_URL to a scratch database (never production)}"
case "$DB_URL" in
  *supabase.co*|*supabase.com*|*pooler*) echo "REFUSED: DB_URL points at a hosted Supabase project"; exit 2 ;;
esac

q() { "$PSQL" "$DB_URL" -q -v ON_ERROR_STOP=1 "$@"; }
say() { printf '\n=== %s\n' "$*"; }

say "target: $("$PSQL" "$DB_URL" -Atc "select current_database()||' @ '||coalesce(inet_server_addr()::text,'local')")"

# The two permission functions are loaded verbatim from the repo, never retyped here.
awk '/CREATE OR REPLACE FUNCTION public\.effective_permission_item/{f=1}
     f{print}
     /^grant execute on function public\.check_permission_item/{if(f) exit}' "$PERMS" > "$TMP/perms.sql"
for fn in effective_permission_item check_permission_item; do
  grep -q "FUNCTION public\.$fn" "$TMP/perms.sql" || { echo "FAIL: could not extract public.$fn from $PERMS"; exit 1; }
done

say "fixture + permission functions"
q -f "$HERE/fixture.sql"
q -f "$TMP/perms.sql"

say "dependency gate: the migration must fail closed when invoices.approve is missing from the catalog"
if "$PSQL" "$DB_URL" -q -v ON_ERROR_STOP=1 >"$TMP/gate.log" 2>&1 <<EOSQL
begin;
delete from public.permission_catalog where key = 'invoices.approve';
\i $MIG
commit;
EOSQL
then
  echo "FAIL: the migration applied without invoices.approve in the catalog"; cat "$TMP/gate.log"; exit 1
fi
grep -q 'DEPENDENCY_MISSING' "$TMP/gate.log" || { echo "FAIL: expected DEPENDENCY_MISSING"; cat "$TMP/gate.log"; exit 1; }
echo "OK: migration refused (transaction rolled back, catalog row restored)"

say "dependency gate: the migration must refuse while an accountant has no custom role"
if "$PSQL" "$DB_URL" -q -v ON_ERROR_STOP=1 >"$TMP/gate2.log" 2>&1 <<EOSQL
begin;
insert into public.user_roles (user_id, role, tenant_id, custom_role_id)
values ('88888888-8888-8888-8888-888888888888','accountant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',null);
\i $MIG
commit;
EOSQL
then
  echo "FAIL: the migration applied while an accountant had no custom role"; cat "$TMP/gate2.log"; exit 1
fi
grep -q 'ACCOUNTANT_WITHOUT_CUSTOM_ROLE' "$TMP/gate2.log" || { echo "FAIL: expected ACCOUNTANT_WITHOUT_CUSTOM_ROLE"; cat "$TMP/gate2.log"; exit 1; }
echo "OK: migration refused (transaction rolled back, the user_roles row is gone)"

say "migration"
q -f "$MIG"

say "behaviour tests"
q -f "$HERE/test_approval_permission.sql"

say "rollback"
q -f "$RB"
q -f "$HERE/test_rollback.sql"

say "the migration re-applies cleanly after a rollback"
q -f "$MIG"

say "FIX-051 grant guard (scripts/check-function-grants.sh)"
DB_URL="$DB_URL" bash "$ROOT/scripts/check-function-grants.sh"

say "ALL GREEN"
