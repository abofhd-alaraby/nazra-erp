#!/usr/bin/env bash
# target_guard_stub.test.sh — إثبات «الرفض قبل أي أثر» بلا قاعدة:
# كل نداء psql بيتسجل، والسؤال بعد كده بسيط: لما الوجهة تبقى غلط، إيه اللي وصل للقاعدة؟
#
# الإجابة المطلوبة: نداء واحد بس — استعلام التعريف (قراءة، والاتصال نفسه read-only).
# الحزمة نفسها ما اتبعتتش، وسطر migration_log ما اتكتبش.
#
# ليه ده إثبات مش حيلة: psql هو الطريق الوحيد لأي كتابة. صفر نداء تنفيذ = صفر كتابة،
# مهما كان اللي جوه الحزمة. والاختبار على الحالة المكسورة (وجهة غلط)، مش على السليمة.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/repo/scripts/deploy" "$TMP/bin"
cp "$ROOT"/scripts/deploy/*.sh "$ROOT"/scripts/deploy/*.sql "$TMP/repo/scripts/deploy/"
cat > "$TMP/repo/scripts/conn.sh" <<'CONN'
export PGHOST=127.0.0.1
export PGDATABASE=postgres
export PGUSER=postgres
export PGPASSWORD=
CONN

# psql مزيّف: بيسجل كل نداء، وبيرد على الاستعلامات اللي الرانر بيسألها.
cat > "$TMP/bin/psql" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$PSQL_LOG"
args="$*"
case "$args" in
  *target_identity.sql*) echo "${STUB_IDENTITY:-testref|copy|127.0.0.1:5432|127.0.0.1|5432|postgres}"; exit 0 ;;
  *backup_gate.sql*)     echo "OK|2026-12-31 00:00:00+00|stub|1|cond2: skipped"; exit 0 ;;
  *signature.sql*)       [ -n "${STUB_SIG:-}" ] && echo "SIG_${STUB_SIG}=0123456789abcdef0123456789abcdef"; exit 0 ;;
  *"select 1"*)          exit 0 ;;
esac
case "$args" in
  *"insert into migration_log"*) printf 'LOGWRITE\n' >> "$PSQL_LOG"; exit 0 ;;
esac
case "$args" in
  *"-c"*"from pg_proc"*|*"-c"*"pg_class"*|*"-c"*"string_agg"*) echo "stubcatsig"; exit 0 ;;
esac
case "$args" in
  *"-f"*) f=$(printf '%s' "$args" | sed -n 's/.*-f \([^ ]*\).*/\1/p'); printf 'EXECUTED:%s\n' "$(basename "$f")" >> "$PSQL_LOG"; exit 0 ;;
esac
exit 0
STUB
chmod +x "$TMP/bin/psql"
export PSQL_LOG="$TMP/psql.log" PSQL_BIN="$TMP/bin/psql"

printf 'insert into public.canary values (2);\n' > "$TMP/pkg.sql"
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)
RUN="$TMP/repo/scripts/deploy/run_package.sh"
fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع '$3' وطلع '$2'"; fail=1; fi; }
reset_log() { : > "$PSQL_LOG"; }

echo "== A. وجهة غلط: المقصود ref:otherref · القاعدة testref"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
echo "$OUT" | grep -q 'REFUSED (target)' && echo "  PASS رفض صريح" || { echo "  FAIL مفيش رفض"; fail=1; }
check "نداءات psql" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "1"
check "النداء الوحيد هو استعلام التعريف" "$(grep -c 'target_identity.sql' "$PSQL_LOG")" "1"
check "الحزمة ما اتبعتتش" "$(grep -c 'EXECUTED:pkg.sql' "$PSQL_LOG" || true)" "0"
check "سطر السجل ما اتكتبش" "$(grep -c 'LOGWRITE' "$PSQL_LOG" || true)" "0"

echo "== B. مفيش وجهة معلنة"
reset_log
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== C. صيغة host على قاعدة مسجّلة"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=host:127.0.0.1:5432 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "الحزمة ما اتبعتتش" "$(grep -c 'EXECUTED:pkg.sql' "$PSQL_LOG" || true)" "0"

echo "== M1. القاعدة بترجع العنوان بقناع /32 والمقصود بلا قناع"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=host:127.0.0.1:5432 STUB_IDENTITY='UNREGISTERED|copy|-|127.0.0.1/32|5432|postgres' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"

echo "== M2. العكس: القاعدة بلا قناع والمقصود بقناع /32"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=host:127.0.0.1/32:5432 STUB_IDENTITY='UNREGISTERED|copy|-|127.0.0.1|5432|postgres' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"

echo "== M3. قناع على قاعدة مسجّلة — صيغة host مرفوضة برضه"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=host:127.0.0.1/32:5432 STUB_IDENTITY='testref|copy|-|127.0.0.1/32|5432|postgres' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "الحزمة ما اتبعتتش" "$(grep -c 'EXECUTED:pkg.sql' "$PSQL_LOG" || true)" "0"

echo "== D. الباب القديم apply_package.sh"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
check "الحزمة ما اتبعتتش" "$(grep -c 'EXECUTED:pkg.sql' "$PSQL_LOG" || true)" "0"
reset_log
OUT=$(env -u NAZRA_EXPECTED_TARGET bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" 2>&1); RC=$?
check "exit code (بلا هاش)" "$RC" "1"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== E. وجهة صح: البوابة مش بترفض دايمًا، والسطر بيسيب الوجهة للقاعدة"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
check "الحزمة اتبعتت" "$(grep -c 'EXECUTED:pkg.sql' "$PSQL_LOG")" "1"
check "سطر السجل اتكتب" "$(grep -c 'LOGWRITE' "$PSQL_LOG")" "1"
LOGINSERT=$(grep 'insert into migration_log' "$PSQL_LOG")
case "$LOGINSERT" in
  *environment*) echo "  FAIL السطر لسه بيبعت environment"; fail=1 ;;
  *) echo "  PASS السطر مبيبعتش environment" ;;
esac
case "$LOGINSERT" in
  *target_ref*|*target_host*) echo "  FAIL السطر بيبعت وجهة بنفسه"; fail=1 ;;
  *) echo "  PASS السطر مبيبعتش وجهة بنفسه" ;;
esac
case "$LOGINSERT" in
  *"'published'"*) echo "  FAIL لسه فيه published ثابتة"; fail=1 ;;
  *) echo "  PASS مفيش published ثابتة" ;;
esac

echo "== F. نمط دوال مطلوب، والبصمة موجودة"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref STUB_SIG=post_document_atomic APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" '^post_document_atomic$' 2>&1); RC=$?
check "exit code" "$RC" "0"
echo "$OUT" | grep -q 'SIG_post_document_atomic=' && echo "  PASS البصمة اتقرأت" || { echo "  FAIL مفيش بصمة"; fail=1; }

echo "== G. نمط مطلوب ومفيش دالة مطابقة — البوابة لازم تسقط مش تقول OK"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" '^no_such_function$' 2>&1); RC=$?
check "exit code" "$RC" "3"
echo "$OUT" | grep -q 'RESULT: FAILED (signature)' && echo "  PASS فشل صريح" || { echo "  FAIL عدّى"; fail=1; }
check "السجل مكتوب UNMEASURED" "$(grep -c 'signature=\[UNMEASURED\]' "$PSQL_LOG")" "1"

echo "== H. signature.sql مش موجود — الرانر يرفض قبل أي اتصال"
mv "$TMP/repo/scripts/deploy/signature.sql" "$TMP/sig.bak"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"
mv "$TMP/sig.bak" "$TMP/repo/scripts/deploy/signature.sql"

echo
[ "$fail" -eq 0 ] && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL"; exit 1; }
