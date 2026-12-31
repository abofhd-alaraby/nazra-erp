#!/bin/bash
# اختبار رجوع 20270101050000_dn_stock_deduction_fix على قاعدة حقيقية.
# التشغيل: ./test_dn_stock_rollback.sh <قاعدة-عليها-الحزمة-كاملة>
#
# **بيكتب على القاعدة**: بيطبّق ملف الرجوع، بيتحقق، وبعدين بيرجّع الترحيل تاني.
# مايتشغّلش على قاعدة محفوظة.
set -u
DB=${1:?اسم القاعدة مطلوب}
cd "$(dirname "$0")/../../.."
MIG=supabase/migrations/20270101050000_dn_stock_deduction_fix.sql
RB=supabase/rollbacks/20270101050000_dn_stock_deduction_fix.rollback.sql
P="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA"
DEF="select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='apply_dn_stock_on_post'"
SRC="select prosrc from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='apply_dn_stock_on_post'"
FAIL=0

echo "=== رجوع 20270101050000 ==="
BEFORE=$($P -c "$DEF"); echo "  قبل:  $BEFORE"

$P -v ON_ERROR_STOP=1 -f "$RB" >/dev/null 2>&1 || { echo "  ✘ ملف الرجوع فشل"; exit 1; }
AFTER=$($P -c "$DEF");  echo "  بعد:  $AFTER"

[ "$AFTER" != "$BEFORE" ] && echo "  ✔ الرجوع غيّر التعريف فعلًا" || { echo "  ✘ الرجوع ما غيّرش حاجة"; FAIL=1; }
$P -c "$SRC" | grep -q "NT001" && { echo "  ✘ NT001 لسه موجود — الرجوع ما شالش الجسم المدموج"; FAIL=1; } || echo "  ✔ NT001 اتشال (فحص كفاية المستند راح مع الترحيل)"
$P -c "$SRC" | grep -q "DOC-01: الإذن" && echo "  ✔ تخطّي DOC-01 فضل (الرجوع بيرجّع لحالة DOC-01، مش قبلها)" || { echo "  ✘ تخطّي DOC-01 ضاع — الرجوع رجع لتعريف أقدم من DOC-01"; FAIL=1; }

echo "  إعادة الترحيل لتَرْك القاعدة على حالها…"
$P -v ON_ERROR_STOP=1 -f "$MIG" >/dev/null 2>&1
# لو الترحيل اللي بعده (TENANT-ISO) مطبَّق، لازم يترجع كمان — الترحيل ده بيعيد
# تعريف نفس الدالة، فإعادة 050000 لوحدها بتشيل فحص العزل.
NEXT=supabase/migrations/20270101060000_tenant_isolation_stock_path.sql
if [ -f "$NEXT" ]; then
  $P -v ON_ERROR_STOP=1 -f "$NEXT" >/dev/null 2>&1
  echo "  (أعيد TENANT-ISO كمان — نفس الدالة)"
fi
RESTORED=$($P -c "$DEF")
[ "$RESTORED" = "$BEFORE" ] && echo "  ✔ الترحيل رجع الجسم المدموج ($RESTORED)" || { echo "  ✘ بعد إعادة الترحيل التعريف $RESTORED مش $BEFORE"; FAIL=1; }

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ✔" || echo "النتيجة: ✘"
exit "$FAIL"
