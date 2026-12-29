#!/usr/bin/env bash
# =====================================================================
# judge-verify.sh — الحكم على فحص SQL بكود الخروج وبالـID، مش بعدّاد.
#
# الاستخدام:
#   judge-verify.sh <dsn> <sql-file> [out-file]                  # يشغّل الفحص ويحكم
#   JUDGE_ONLY=1 JUDGE_RC=0 judge-verify.sh x <sql> <out-file>   # يحكم على مخرج موجود
#
# أكواد الخروج: ٠ = PASS_FULL · ٢ = PASS_PARTIAL (تغطية ناقصة، مش نجاح كامل) · ١ = FAIL
#
# ليه مش `set -e` + `pipefail`: قِسناها. `set -o pipefail` لوحده بيخلّي كود خروج
# الأنبوب ١، بس السكربت بيكمّل عادي. فالحكم مش معتمد على `-e`: بنقرا `${PIPESTATUS[0]}`
# بنفسنا، وكل شرط بيتفحص صريح، والسكربت بيخرج بكود واحد في الآخر هو الحكم.
#
# شرط النجاح كله لازم يتحقق:
#   1. كود خروج psql = ٠ (انهيار الاتصال مش "صفر فشل").
#   2. كتابة ملف المخرج نجحت (فشل `tee` = مفيش دليل، مش نجاح).
#   3. سطر `RSLT env=` واحد بالظبط وقيمته ٠ — غيابه أو تعدده = البيئة غير مقيسة = فشل.
#   4. صفر أخطاء خام (`psql: error` · `ERROR:`) **مش حاملة نتيجة مهيكلة كاملة**.
#   5. صفر سطور `RSLT fail`.
#   6. كل ID اتنفذ موجود في الملف (مفيش ID مخترع)، ومفيش ID اتكرر.
#   7. كل ID متوقع (OK_*) اتنفذ — أو اتغطّى بسطر skip **من القايمة المعروفة** بيسمّيه
#      في `covering=`. أي `covering=` على سطر مش معروف بيتجاهَل (ومابيغطّيش حاجة).
# الحكم بيفرّق: تغطية كاملة ⇒ PASS_FULL · فيه تغطية ناقصة ⇒ PASS_PARTIAL (خروج ٢).
# =====================================================================
set -uo pipefail

PSQL_BIN=${PSQL_BIN:-psql}
DSN=${1:?dsn}
SQL=${2:?sql-file}
OUT=${3:-/tmp/judge.out}

# قايمة السكيب المعروفة — ثابتة هنا، مش مقروءة من المخرج.
KNOWN_SKIPS="SKIP_MUTATING_BASELINE SKIP_ELEVATED_CASE3 SKIP_ELEVATED_CASE4 SKIP_MUTATING_12A SKIP_MUTATING_12B"
known_re=$(printf '%s' "$KNOWN_SKIPS" | tr ' ' '|')

if [ "${JUDGE_ONLY:-0}" = "1" ]; then
  rc=${JUDGE_RC:-0}; logwrite=${JUDGE_LOGWRITE:-0}
  [ -f "$OUT" ] || { echo "VERDICT=FAIL;NO_OUTPUT_FILE=$OUT"; exit 1; }
else
  "$PSQL_BIN" "$DSN" -X -q -v ON_ERROR_STOP=0 -f "$SQL" 2>&1 | tee "$OUT"
  # لازم التقاط المصفوفة مرة واحدة: أي أمر بينهم بيصفّر PIPESTATUS.
  pipe_status=( "${PIPESTATUS[@]}" )
  rc=${pipe_status[0]}; logwrite=${pipe_status[1]:-0}
fi

# سطر نتيجة مهيكل: الوسم + ID (الأرقام العربية-الهندية داخلة في الـID عمدًا).
STRUCT='RSLT (ok|fail|skip|info) [A-Z_0-9٠-٩]+'
ids_of() { grep -oE "$STRUCT" "$1" 2>/dev/null | awk '{print $2" "$3}'; }

expected_all=$(ids_of "$SQL" | awk '{print $2}' | sort -u)
expected_ok=$(ids_of "$SQL" | awk '$1=="ok"{print $2}' | sort -u)
ran=$(ids_of "$OUT")
ran_all=$(printf '%s\n' "$ran" | awk 'NF{print $2}' | sort -u)

dup=$(printf '%s\n' "$ran" | awk 'NF{print $2}' | sort | uniq -d | paste -sd, -)
unknown=$(comm -13 <(printf '%s\n' "$expected_all") <(printf '%s\n' "$ran_all") | paste -sd, -)
fails=$(printf '%s\n' "$ran" | awk '$1=="fail"{print $2}' | sort -u | paste -sd, -)
skips=$(printf '%s\n' "$ran" | awk '$1=="skip"{print $2}' | sort -u | paste -sd, -)
ok_ids=$(printf '%s\n' "$ran" | awk '$1=="ok"{print $2}' | sort -u)

# التغطية: بس من سطر skip معروف، وبس اللي بيسمّي IDs.
covered=$(grep -E "RSLT skip ($known_re)\b" "$OUT" 2>/dev/null \
          | grep -oE 'covering=[A-Z_0-9٠-٩,]+' | sed 's/covering=//' | tr ',' '\n' | sort -u)
missing=$(comm -23 <(printf '%s\n' "$expected_ok") <(printf '%s\n' "$ok_ids" | cat - <(printf '%s\n' "$covered") | sort -u) | paste -sd, -)

# البيئة: سطر واحد بالظبط.
envn=$(grep -cE 'RSLT env=[0-9]+' "$OUT" 2>/dev/null || true)
env=$(grep -oE 'RSLT env=[0-9]+' "$OUT" 2>/dev/null | tail -1 | cut -d= -f2)
# الأخطاء الخام: أي خطأ **مش** حامل نتيجة مهيكلة كاملة.
raw=$(grep -E 'psql: error|ERROR:' "$OUT" 2>/dev/null | grep -vE "$STRUCT" | grep -c . || true)

measured=$(grep -c 'RSLT info MEASURED_' "$OUT" 2>/dev/null || true)
n_exp=$(printf '%s\n' "$expected_ok" | grep -c . || true)
n_ran=$(printf '%s\n' "$ok_ids" | grep -c . || true)
n_cov=$(printf '%s\n' "$covered" | grep -c . || true)

echo "JUDGE rc=$rc · logwrite=$logwrite · env=${env:-unset}(lines=$envn) · raw=$raw · expected_ok=$n_exp · ran=$n_ran · covered=$n_cov · measured=$measured"
echo "JUDGE skips=${skips:-none} · covering=${covered:+$(printf '%s\n' "$covered" | paste -sd, -)}"

reasons=""
[ "$rc" -eq 0 ] || reasons="$reasons;RC=$rc(psql انهار أو قفل الاتصال)"
[ "$logwrite" -eq 0 ] || reasons="$reasons;LOG_WRITE_FAILED=$logwrite(مفيش ملف مخرج موثوق)"
[ "$envn" -eq 1 ] || reasons="$reasons;ENV_LINES=$envn(لازم سطر env واحد بالظبط)"
[ "${env:-1}" = "0" ] || reasons="$reasons;ENV=${env:-unset}(البيئة غير مقيسة أو غير سليمة)"
[ "$raw" -eq 0 ] || reasons="$reasons;RAW_ERRORS=$raw"
[ -z "$fails" ] || reasons="$reasons;FAILED=$fails"
[ -z "$dup" ] || reasons="$reasons;DUPLICATE_IDS=$dup"
[ -z "$unknown" ] || reasons="$reasons;UNKNOWN_IDS=$unknown"
[ -z "$missing" ] || reasons="$reasons;MISSING_CHECKS=$missing"

if [ -n "$reasons" ]; then
  echo "VERDICT=FAIL${reasons}"
  exit 1
fi
if [ -n "$skips$covered" ]; then
  echo "VERDICT=PASS_PARTIAL · $n_ran/$n_exp اتنفذوا · $n_cov اتغطّوا بسكيب مسمّى (${skips:-none}) — مش تغطية كاملة"
  exit 2
fi
echo "VERDICT=PASS_FULL · $n_ran/$n_exp اتنفذوا · صفر سكيب · صفر تغطية"
exit 0
