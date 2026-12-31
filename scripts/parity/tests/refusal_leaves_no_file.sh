#!/usr/bin/env bash
# اختبار الرفض: لو المولّد رفض، مفيش أي ملف بيتكتب — لا ميجريشن ولا rollback.
#
# الطريقة: نصدّر نسخة مسمومة من التصدير فيها توقيع مش موجود في القاعدة،
# فالمولّد لازم يرفض (exit 2) وميسيبش أثر. وبعدها نفس المولّد بالتصدير الحقيقي
# لازم ينجح ويكتب الملفين.
#
# التشغيل: PGHOST=... PGPORT=... PGUSER=... bash scripts/parity/tests/refusal_leaves_no_file.sh <dsn>
set -uo pipefail
DSN=${1:?لازم اسم قاعدة البناء}
EXP=docs/measurements/PUBLISHED_FUNCTIONS.sql
GEN=scripts/parity/build_grants_reconcile.py
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/migrations" "$TMP/rollbacks"

# تصدير مسموم: توقيع مش موجود في القاعدة
cp "$EXP" "$TMP/poison.sql"
cat >> "$TMP/poison.sql" <<'SQL'

-- ===== this_signature_does_not_exist_xyz(text) | prosecdef=False | proconfig=(none) | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=void =====
CREATE OR REPLACE FUNCTION public.this_signature_does_not_exist_xyz(_a text)
 RETURNS void LANGUAGE sql AS $function$ select 1 $function$;
SQL

python3 "$GEN" --export "$TMP/poison.sql" --dsn "$DSN" --outdir "$TMP/migrations" \
  --version 20991231000001 --name refusal_probe > "$TMP/refuse.out" 2>&1
rc=$?
after_m=$(ls "$TMP/migrations" | wc -l)
after_r=$(ls "$TMP/rollbacks" | wc -l)
if [ "$rc" -ne 2 ]; then
  echo "FAIL: الرفض مرجّعش exit 2 (طلع $rc)"; cat "$TMP/refuse.out"; exit 1
fi
if [ "$after_m" -ne 0 ] || [ "$after_r" -ne 0 ]; then
  echo "FAIL: الرفض ساب مخرج جزئي — migrations=$after_m rollbacks=$after_r"; exit 1
fi
echo "OK: الرفض exit=2 وساب migrations=0 rollbacks=0"

python3 "$GEN" --export "$EXP" --dsn "$DSN" --outdir "$TMP/migrations" \
  --version 20991231000002 --name success_probe > "$TMP/ok.out" 2>&1
rc2=$?
ok_m=$(ls "$TMP/migrations" | wc -l)
ok_r=$(ls "$TMP/rollbacks" | wc -l)
if [ "$rc2" -ne 0 ] || [ "$ok_m" -ne 1 ] || [ "$ok_r" -ne 1 ]; then
  echo "FAIL: حالة النجاح — exit=$rc2 migrations=$ok_m rollbacks=$ok_r"; cat "$TMP/ok.out"; exit 1
fi
echo "OK: حالة النجاح كتبت migrations=1 rollbacks=1"
