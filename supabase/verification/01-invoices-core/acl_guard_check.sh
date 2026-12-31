#!/usr/bin/env bash
# حارس خط أساس المنح — **فحص مستقل**، مش بس نداء جوه الترحيل.
# الحارس اللي بيشتغل مرة واحدة وقت الترحيل مش حارس: أي حزمة بعد كده مش هتشغله.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة للفحص}
PH=${PGHOST:-/tmp}; PP=${PGPORT:-5434}; PU=${PGUSER:-postgres}
out=$(psql -h "$PH" -p "$PP" -U "$PU" -d "$DB" -X -tA -v ON_ERROR_STOP=1 \
      -c "select public.nz_assert_function_acl();" 2>&1)
rc=$?
if [ $rc -eq 0 ]; then
  echo "  ✔ الحارس عدّى — مجموعة الدوال المفتوحة مطابقة للقايمة البيضا"
  echo "النتيجة: ✔"; exit 0
fi
echo "  ✘ الحارس رفض:"
echo "$out" | head -5 | sed 's/^/     /'
echo "النتيجة: ✘"; exit 1
