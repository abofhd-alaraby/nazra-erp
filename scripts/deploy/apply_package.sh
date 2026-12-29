#!/usr/bin/env bash
# apply_package.sh — ينفّذ حزمة SQL في معاملة واحدة ويحكم على المخرج وكود الخروج مع بعض.
#
#   ./apply_package.sh <file.sql>
#   ./apply_package.sh --self-test        # اختبار الحكم نفسه، بلا قاعدة
#
# السبب: psql -1 بيرجع 0 لما الملف جواه ON_ERROR_STOP off حتى لو أول سطر فشل
# (اتشاف 2026-12-28 مع حزمة H01: 57 خطأ و EXIT=0). الحكم هنا على المخرج.
#
# **وكود الخروج داخل في الحكم (2026-12-29).** الحكم على اللوج لوحده كان بيقول
# `RESULT: OK` لما psql يفشل من عنده هو: `psql: error: could not open file …`
# بحروف صغيرة مكنتش بتطابق أي نمط، و`RC` كان بيتطبع ومش بيتحاكم عليه. يعني حزمة
# ما اشتغلتش خالص كانت بتتسجل ناجحة. الاتنين اتقفلوا، و`--self-test` بيثبتهم.
set -uo pipefail

# الحكم في دالة واحدة عشان الاختبار يناديها بنفس الكود اللي بيحكم في التشغيل.
#   $1 = كود خروج psql · $2 = ملف اللوج
# بيرجّع 0 = ناجح · 3 = فاشل، وبيطبع سبب الحكم.
judge() {
  local rc="$1" log="$2"
  local client aborted real
  # أخطاء psql من عنده (حروف صغيرة): ملف مش مقروء، خيار غلط، \i فاشل، إلخ.
  client=$(grep -ciE '^psql: error' "$log" || true)
  aborted=$(grep -c 'ABORTED' "$log" || true)
  real=$(grep -E '^psql:.*(ERROR|FATAL)' "$log" | grep -vc 'current transaction is aborted' || true)
  client=${client:-0}; aborted=${aborted:-0}; real=${real:-0}

  echo "psql exit code : $rc"
  echo "error lines    : $real"
  echo "client errors  : $client   (psql: error — بحروف صغيرة)"
  echo "aborted markers: $aborted"
  if [ "$rc" -ne 0 ] || [ "$real" -gt 0 ] || [ "$aborted" -gt 0 ] || [ "$client" -gt 0 ]; then
    [ "$rc" -ne 0 ] && echo "REASON: psql exited $rc"
    [ "$real" -gt 0 ] && echo "REASON: server errors in log ($real)"
    [ "$aborted" -gt 0 ] && echo "REASON: aborted transaction markers ($aborted)"
    [ "$client" -gt 0 ] && echo "REASON: psql client errors ($client)"
    grep -E '^psql:.*(ERROR|FATAL|ABORTED)|^psql: error' "$log" \
      | grep -v 'current transaction is aborted' | head -10
    return 3
  fi
  return 0
}

# اختبار الحكم: بيشتغل بلا قاعدة وبلا شبكة. أي تراجع في المنطق بيسقط هنا.
if [ "${1:-}" = "--self-test" ]; then
  tmp=$(mktemp -d)
  fail=0
  printf '%s\n' 'psql: error: could not open file "missing.sql": No such file or directory' > "$tmp/client.log"
  printf '%s\n' 'psql:missing.sql:3: ERROR:  syntax error at or near "foo"' > "$tmp/server.log"
  printf '%s\n' 'psql: error: connection to server failed: FATAL:  password authentication failed' > "$tmp/conn.log"
  printf '%s\n' 'CREATE TABLE' 'COMMIT' > "$tmp/clean.log"

  judge 2 "$tmp/client.log" >/dev/null && { echo "SELFTEST FAIL: client error judged OK"; fail=1; }
  judge 0 "$tmp/server.log" >/dev/null && { echo "SELFTEST FAIL: server error judged OK"; fail=1; }
  judge 2 "$tmp/conn.log"   >/dev/null && { echo "SELFTEST FAIL: connection failure judged OK"; fail=1; }
  judge 0 "$tmp/clean.log"  >/dev/null || { echo "SELFTEST FAIL: clean log judged FAILED"; fail=1; }
  judge 2 "$tmp/clean.log"  >/dev/null && { echo "SELFTEST FAIL: non-zero exit with clean log judged OK"; fail=1; }
  rm -rf "$tmp"
  if [ "$fail" -eq 0 ]; then echo "SELFTEST OK: 5/5"; exit 0; fi
  echo "SELFTEST FAILED"; exit 1
fi

FILE="${1:?usage: apply_package.sh <file.sql> | --self-test}"
[ -f "$FILE" ] || { echo "FAIL: $FILE not found"; exit 2; }
[ -r "$FILE" ] || { echo "FAIL: $FILE not readable"; exit 2; }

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

# اللوج في مكان ثابت مش mktemp: الأثر لازم يفضل بعد ما الشل يقفل.
# APPLY_LOG_DIR يحدد المكان؛ الافتراضي /var/log/nazra-deploy ولو مش قابل للكتابة
# بيرجع لـ$TMPDIR. الاسم فيه الوقت واسم الملف عشان كل تنفيذ يبقى له ملف.
LOG_DIR="${APPLY_LOG_DIR:-/var/log/nazra-deploy}"
mkdir -p "$LOG_DIR" 2>/dev/null || LOG_DIR="${TMPDIR:-/tmp}"
LOG="$LOG_DIR/apply_package.$(date +%Y%m%dT%H%M%S).$(basename "$FILE").log"
: > "$LOG" 2>/dev/null || { echo "FAIL: cannot write log $LOG"; exit 2; }
echo "log            : $LOG"

psql -h "${PGHOST:-127.0.0.1}" -p "${PGPORT:-5434}" -U "${PGUSER:-postgres}" -X -1 -v ON_ERROR_STOP=0 -f "$FILE" > "$LOG" 2>&1
RC=$?

# صف في migration_log من السكربت نفسه — الأثر في القاعدة مش في /tmp.
# القيد الفريد (filename, file_sha256) معناه: ملف اتنفّذ بنجاح قبل كده ما ينفعش
# يتكتب له صف تاني. فالفشل بعد نجاح سابق بيتسجل في اللوج الثابت بس، والسكربت
# بيقول ده صريح بدل ما يسكت.
record_ledger() {
  local verdict="$1" rc="$2"
  local sha lines env base out
  sha=$(sha256sum "$FILE" | cut -d' ' -f1)
  lines=$(wc -l < "$FILE" | tr -d ' ')
  env="${APPLY_ENVIRONMENT:-published}"
  base=$(basename "$FILE")
  out=$(psql -h "${PGHOST:-127.0.0.1}" -p "${PGPORT:-5434}" -U "${PGUSER:-postgres}" \
        -X -At -v ON_ERROR_STOP=1 \
        -v f="$base" -v s="$sha" -v l="$lines" -v e="$env" \
        -v n="$verdict: rc=$rc · log=$LOG" \
        -c "insert into public.migration_log(filename, file_sha256, file_lines, environment, note)
            values (:'f', :'s', :'l'::int, :'e', :'n')
            on conflict (filename, file_sha256) do nothing
            returning id" 2>&1)
  if [ $? -ne 0 ]; then
    echo "LEDGER: مفيش صف اتكتب — $out"
  elif [ -n "$out" ]; then
    echo "LEDGER: صف $verdict اتكتب في migration_log (id=$out)"
  else
    echo "LEDGER: صف موجود بالفعل لنفس (filename, sha256) — مفيش كتابة (السجل append-only). التفاصيل في $LOG"
  fi
}

if judge "$RC" "$LOG"; then
  echo "RESULT: OK — no errors in the output and psql exited 0"
  tail -5 "$LOG"
  record_ledger "APPLY" "$RC"
  exit 0
fi
echo "RESULT: FAILED — rolled back by -1"
record_ledger "ROLLBACK" "$RC"
exit 3
