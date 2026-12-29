#!/usr/bin/env bash
# =====================================================================
# judge-verify.sh — الحكم على فحص SQL بكود الخروج وبالـID، مش بعدّاد.
#
# الاستخدام:
#   judge-verify.sh <dsn> <sql-file> [out-file]     # يشغّل الفحص ويحكم
#   JUDGE_ONLY=1 JUDGE_RC=0 judge-verify.sh x <sql> <out-file>   # يحكم على مخرج موجود
#
# ليه مش `set -e` + `pipefail`: قِسناها. `set -o pipefail` لوحده بيخلّي كود خروج
# الأنبوب ١، بس السكربت بيكمّل عادي — لأن `pipefail` بيغيّر كود الخروج مش مسار التنفيذ.
# فالحكم هنا مش معتمد على `-e` خالص: بنقرا `${PIPESTATUS[0]}` بنفسنا، وكل شرط بيتفحص
# صريح، والسكربت بيخرج بكود واحد في الآخر هو الحكم.
#
# شرط النجاح كله لازم يتحقق:
#   1. كود خروج psql = ٠ (انهيار الاتصال مش "صفر فشل").
#   2. سطر `RSLT env=0` موجود — غيابه = البيئة غير مقيسة = فشل.
#   3. صفر أخطاء خام (`psql: error` · `ERROR:`) مش موسومة `RSLT`.
#   4. صفر سطور `RSLT fail`.
#   5. كل ID اتنفذ موجود في الملف (مفيش ID مخترع)، ومفيش ID اتكرر.
#   6. كل ID متوقع (OK_*) اتنفذ أو اتغطّى بسطر skip بيسمّيه في `covering=`.
# السكيب بيتطبع بالاسم، مش بيتخصم من عدّاد.
# =====================================================================
set -uo pipefail

PSQL_BIN=${PSQL_BIN:-psql}
DSN=${1:?dsn}
SQL=${2:?sql-file}
OUT=${3:-/tmp/judge.out}

if [ "${JUDGE_ONLY:-0}" = "1" ]; then
  rc=${JUDGE_RC:-0}
  [ -f "$OUT" ] || { echo "VERDICT=FAIL"; echo "REASON: مفيش ملف مخرج: $OUT"; exit 1; }
else
  "$PSQL_BIN" "$DSN" -X -q -v ON_ERROR_STOP=0 -f "$SQL" 2>&1 | tee "$OUT"
  rc=${PIPESTATUS[0]}
fi

# استخراج "نوع ID" من سطر RSLT. الأرقام العربية-الهندية داخلة في الـID عمدًا.
ids_of() { grep -oE "RSLT (ok|fail|skip) [A-Z_0-9٠-٩]+" "$1" 2>/dev/null | awk '{print $2" "$3}'; }

expected=$(ids_of "$SQL" | awk '$1=="ok"||$1=="fail"{print $2}' | sort -u)
expected_all=$(ids_of "$SQL" | awk '{print $2}' | sort -u)
ran=$(ids_of "$OUT")
ran_all=$(printf '%s\n' "$ran" | awk 'NF{print $2}' | sort -u)

dup=$(printf '%s\n' "$ran" | awk 'NF{print $2}' | sort | uniq -d | paste -sd, -)
unknown=$(comm -13 <(printf '%s\n' "$expected_all") <(printf '%s\n' "$ran_all") | paste -sd, -)
fails=$(printf '%s\n' "$ran" | awk '$1=="fail"{print $2}' | paste -sd, -)
skips=$(printf '%s\n' "$ran" | awk '$1=="skip"{print $2}' | sort -u | paste -sd, -)
ok_ids=$(printf '%s\n' "$ran" | awk '$1=="ok"{print $2}' | sort -u)

# التغطية: سطر skip بيسمّي الـIDs اللي حلّ محلّها.
covered=$(grep -oE 'covering=[A-Z_0-9٠-٩,]+' "$OUT" 2>/dev/null | sed 's/covering=//' | tr ',' '\n' | sort -u)
required=$(comm -23 <(printf '%s\n' "$expected" | grep '^OK_') <(printf '%s\n' "$covered"))
missing=$(comm -23 <(printf '%s\n' "$required") <(printf '%s\n' "$ok_ids") | paste -sd, -)

env=$(grep -oE 'RSLT env=[0-9]+' "$OUT" | tail -1 | cut -d= -f2)
raw=$(grep -E 'psql: error|ERROR:' "$OUT" 2>/dev/null | grep -vc 'RSLT' || true)

echo "JUDGE rc=$rc · env=${env:-unset} · raw=$raw · checks_expected=$(printf '%s\n' "$required" | grep -c .) · checks_ran=$(printf '%s\n' "$ok_ids" | grep -c .) · measured=$(grep -c 'RSLT info MEASURED_' "$OUT" 2>/dev/null || true)"
echo "JUDGE skips=${skips:-none} · covered=${covered:+$(printf '%s\n' "$covered" | paste -sd, -)}"

reasons=""
[ "$rc" -eq 0 ] || reasons="$reasons;RC=$rc(psql انهار أو قفل الاتصال)"
[ "${env:-1}" = "0" ] || reasons="$reasons;ENV=${env:-unset}(البيئة غير مقيسة أو غير سليمة)"
[ "$raw" -eq 0 ] || reasons="$reasons;RAW_ERRORS=$raw"
[ -z "$fails" ] || reasons="$reasons;FAILED=$fails"
[ -z "$dup" ] || reasons="$reasons;DUPLICATE_IDS=$dup"
[ -z "$unknown" ] || reasons="$reasons;UNKNOWN_IDS=$unknown"
[ -z "$missing" ] || reasons="$reasons;MISSING_CHECKS=$missing"

if [ -z "$reasons" ]; then
  echo "VERDICT=PASS · كل الفحوص المتوقعة اتنفذت بالـID · skips=${skips:-none} (مسمّاة فوق)"
  exit 0
fi
echo "VERDICT=FAIL${reasons}"
exit 1
