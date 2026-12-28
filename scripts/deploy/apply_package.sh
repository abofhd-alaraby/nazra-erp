#!/usr/bin/env bash
# apply_package.sh — ينفّذ حزمة SQL في معاملة واحدة ويحكم على المخرج، مش على كود الخروج.
#
#   ./apply_package.sh <file.sql>
#
# السبب: psql -1 بيرجع 0 لما الملف جواه ON_ERROR_STOP off حتى لو أول سطر فشل
# (اتشاف 2026-12-28 مع حزمة H01: 57 خطأ و EXIT=0). الحكم هنا على المخرج.
set -uo pipefail
FILE="${1:?usage: apply_package.sh <file.sql>}"
[ -f "$FILE" ] || { echo "FAIL: $FILE not found"; exit 2; }

# D-422: لا تنفيذ بلا نسخة احتياطية أحدث من آخر تغيير على القاعدة.
if [ "${PGHOST:-127.0.0.1}" != "127.0.0.1" ]; then
  GATE=$(psql -X -At -f "$(dirname "$0")/backup_gate.sql" 2>&1 | tail -1)
  case "$GATE" in
    OK\|*) : ;;
    *) echo "REFUSED (D-422): $GATE"; echo "  اعمل نسخة احتياطية ناجحة الأول، وبعدها أعد المحاولة."; exit 4 ;;
  esac
else
  echo "NOTE (D-422): نسخة قياس محلية — بوابة النسخة الاحتياطية متخطاة."
fi

LOG=$(mktemp)
psql -h "${PGHOST:-127.0.0.1}" -p "${PGPORT:-5434}" -U "${PGUSER:-postgres}" -X -1 -v ON_ERROR_STOP=0 -f "$FILE" > "$LOG" 2>&1
RC=$?

ERRS=$(grep -cE '^psql:.*(ERROR|FATAL|ABORTED)' "$LOG" || true)
ABORTED=$(grep -cE 'ABORTED' "$LOG" || true)
REAL=$(grep -E '^psql:.*(ERROR|FATAL)' "$LOG" | grep -vc 'current transaction is aborted' || true)

echo "psql exit code : $RC   (مش دليل على النجاح لو الملف فيه ON_ERROR_STOP off)"
echo "error lines    : $ERRS"
echo "aborted markers: $ABORTED"
echo "real errors    : $REAL   (بعد استثناء current transaction is aborted)"
if [ "$REAL" -gt 0 ] || [ "$ABORTED" -gt 0 ]; then
  echo "RESULT: FAILED — rolled back by -1"
  grep -E '^psql:.*(ERROR|FATAL|ABORTED)' "$LOG" | grep -v 'current transaction is aborted' | head -10
  exit 3
fi
echo "RESULT: OK — no real errors in the output"
tail -5 "$LOG"
