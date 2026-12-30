#!/usr/bin/env bash
# ذرّية رجوع 20261230104000: فشل مزروع في آخر الملف — هل القاعدة رجعت لحالتها؟
# الاستخدام: rollback_atomicity_check.sh "<dsn>"   (قاعدة مبنية من نفس الميجريشنات)
set -u
DSN=${1:?usage: rollback_atomicity_check.sh "<dsn>"}
PSQL=$(command -v psql)
cd "$(dirname "$0")/../.." || exit 1
F=supabase/rollbacks/20261230104000_shape_parity_pkey_and_status_chk_rollback.sql

state() {
  "$PSQL" -X -q -A -t -d "$DSN" -c "
    select coalesce((select pg_get_constraintdef(oid) from pg_constraint
                     where conrelid='private.truncate_revoke_before'::regclass and contype='p'),'لا يوجد')
    || ' | ' ||
    coalesce((select pg_get_constraintdef(oid) from pg_constraint where conname='backup_runs_status_chk'),'لا يوجد')"
}

echo "## الرأس: $(git rev-parse HEAD) · شجرة الميجريشنات: $(git rev-parse HEAD:supabase/migrations)"
echo "## الخطوة ١: رجوع 107000 و106000 و105000 (تمهيد للوصول لـ104000)"
for f in 20261230107000_grants_tenants_write_authenticated_rollback 20261230106000_grants_match_live_residual_rollback 20261230105000_revert_h01a_tenant_policies_rollback; do
  "$PSQL" -X -q -v ON_ERROR_STOP=1 -d "$DSN" -f "supabase/rollbacks/$f.sql" >/dev/null 2>&1 && echo "    $f: تم" || echo "    $f: فشل"
done

before=$(state)
echo "## الخطوة ٢: الحالة قبل رجوع 104000"
echo "    $before"

echo "## الخطوة ٣: نفس ملف الرجوع + فشل مزروع في آخره (select 1/0) داخل معاملة واحدة"
TMP=$(mktemp); cat "$F" > "$TMP"; echo "select 1/0;" >> "$TMP"
out=$("$PSQL" -X -q --single-transaction -v ON_ERROR_STOP=1 -d "$DSN" -f "$TMP" 2>&1); rc=$?
rm -f "$TMP"
echo "    exit=$rc"
printf '%s\n' "$out" | grep -E '^(ERROR|psql:.*ERROR)' | head -2 | sed 's/^/    /'

after=$(state)
echo "## الخطوة ٤: الحالة بعد الفشل المزروع"
echo "    $after"
if [ "$before" = "$after" ]; then
  echo "## الحكم: ذرّي — القاعدة رجعت لحالتها الكاملة، ولا جزء من الرجوع ثبت"
else
  echo "## الحكم: غير ذرّي — الحالة اتغيرت رغم الفشل"
fi
