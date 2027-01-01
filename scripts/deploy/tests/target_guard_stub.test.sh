#!/usr/bin/env bash
# target_guard_stub.test.sh — إثبات «الرفض قبل التنفيذ» بلا قاعدة:
# كل نداء psql بيتسجل، والسؤال بعد كده بسيط: لما الوجهة تبقى غلط، إيه اللي وصل للقاعدة؟
#
# الإجابة المطلوبة: نداء واحد بس — استعلام التعريف (قراءة). الحزمة نفسها ما اتبعتتش.
# psql هو الطريق الوحيد لأي كتابة، فصفر نداء تنفيذ = صفر كتابة، مهما كان جوه الحزمة.
#
# وبيتأكد كمان إن التنفيذ بيحصل في نداء واحد يحمل: تأكيد الهوية + الحزمة + سطر السجل
# (نفس الاتصال ونفس المعاملة)، وإن حالات الفشل المختلفة بتطلع بأكواد مختلفة.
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

cat > "$TMP/bin/psql" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$PSQL_LOG"

# الوسائط بتتفك بالترتيب: -f بياخد اللي بعده كاسم ملف. المطابقة على نص "‎-f"
# كانت بتقع على أي شرطة متبوعة بحرف f — زي في UUID فيه "-f..." — فالاختبار كان
# بيقلب عشوائي (اتشاف 3 مرات في 15 تشغيلة، ومرة على CI).
file=""; prev=""
for a in "$@"; do
  [ "$prev" = "-f" ] && file="$a"
  prev="$a"
done

if [ -n "$file" ]; then
  case "$file" in
    */target_identity.sql)
      if [ "${STUB_GARBAGE:-}" = "1" ]; then printf 'not|a|shape\n'; else echo "${STUB_IDENTITY:-testref0000000000000|copy|127.0.0.1:5432|127.0.0.1|5432|postgres}"; fi
      exit 0 ;;
    */catalog_signature.sql)
      if [ "${STUB_SIG_INVALID:-}" = "1" ]; then echo "not-a-signature"; else echo "0123456789abcdef0123456789abcdef"; fi
      exit 0 ;;
    */backup_gate.sql)
      if [ "${STUB_TAMPER:-}" = "1" ]; then
        chmod u+w "$file" 2>/dev/null && printf -- '-- tampered after the hash\n' >> "$file"
      fi
      echo "OK|2026-12-31 00:00:00+00|stub|1|cond2: skipped"; exit 0 ;;
    *)
      if grep -q 'insert into public.migration_log' "$file" 2>/dev/null; then
        cp "$file" "$TMP/lastwrap" 2>/dev/null || true
        printf 'EXEC\n' >> "$PSQL_LOG"
        # dry run: الرانر بيحط رفع متعمد في آخر اللفافة، والحكم عليه من المخرج.
        if grep -q 'DRYRUN_ROLLBACK:' "$file"; then
          [ "${STUB_DRY_FAIL:-}" = "1" ] && { echo "psql: error: syntax error at or near \"oops\""; exit 3; }
          reach=$(grep -o 'DRYRUN_REACHED_END:[A-Za-z0-9-]*' "$file" | head -1)
          roll=$(grep -o 'DRYRUN_ROLLBACK:[A-Za-z0-9-]*' "$file" | head -1)
          [ "${STUB_DRY_NOREACH:-}" = "1" ] || echo "NOTICE:  $reach"
          echo "ERROR:  $roll"
          [ "${STUB_DRY_EXIT0:-}" = "1" ] && exit 0
          exit 3
        fi
        [ "${STUB_ALREADY:-}" = "1" ] && { echo "psql: error: ALREADY_APPLIED: الحزمة pkg ببصمة x ليها صف"; exit 1; }
        [ "${STUB_DUPKEY:-}" = "1" ] && { echo "psql: error: duplicate key value violates unique constraint \"migration_log_filename_sha_key\""; exit 1; }
        [ "${STUB_EXEC_FAIL:-}" = "1" ] && { grep -o 'NAZRA_BODY_START:[A-Za-z0-9-]*' "$file" | head -1; echo "psql: error: stub failure"; exit 1; }
        [ "${STUB_NOBODY:-}" = "1" ] && { echo "psql: error: failed before the body"; exit 1; }
        exit 0
      fi
      printf 'OTHER_F:%s\n' "$(basename "$file")" >> "$PSQL_LOG"; exit 0 ;;
  esac
fi

case "$*" in
  *"select 1"*) exit 0 ;;
  *"count(*) from public.migration_log"*) echo "${STUB_ROWS:-0}"; exit 0 ;;
  *"count(*) from pg_trigger"*) echo "${STUB_TRIGGERS:-3}"; exit 0 ;;
  *"select target_ref, target_host"*) echo "${STUB_ROWVAL-testref0000000000000|127.0.0.1:5432|copy|2026-12-31 00:00:00+00}"; exit 0 ;;
  *"string_agg"*) echo "stubcatsig"; exit 0 ;;
esac
exit 0
STUB
chmod +x "$TMP/bin/psql"
export PSQL_LOG="$TMP/psql.log" PSQL_BIN="$TMP/bin/psql" TMP

printf 'insert into public.canary values (2);\n' > "$TMP/pkg.sql"
SHA=$(sha256sum "$TMP/pkg.sql" | cut -d' ' -f1)
RUN="$TMP/repo/scripts/deploy/run_package.sh"
fail=0
check() { if [ "$2" = "$3" ]; then echo "  PASS $1 ($3)"; else echo "  FAIL $1 — متوقع '$3' وطلع '$2'"; fail=1; fi; }
reset_log() { : > "$PSQL_LOG"; rm -f "$TMP/lastwrap"; }

echo "== A. وجهة غلط: المقصود ref:otherref000000000000 · القاعدة testref"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "1"
check "النداء الوحيد استعلام التعريف" "$(grep -c 'target_identity.sql' "$PSQL_LOG")" "1"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"

echo "== B. مفيش وجهة معلنة"
reset_log
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== C. صيغة host — مش اعتماد"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=host:127.0.0.1:5432 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== D. مخرج هوية مش متوقع — رفض، مش تحذير"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_GARBAGE=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "6"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"

echo "== E. وجهة صح — تنفيذ واحد يحمل التأكيد والحزمة والسجل"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
check "نداء تنفيذ واحد" "$(grep -c '^EXEC' "$PSQL_LOG")" "1"
check "اللفافة فيها تأكيد الهوية" "$(grep -c 'TARGET_MISMATCH' "$TMP/lastwrap")" "1"
check "اللفافة فيها الحزمة" "$(grep -c 'public.canary' "$TMP/lastwrap")" "1"
check "اللفافة فيها سطر السجل" "$(grep -c 'insert into public.migration_log' "$TMP/lastwrap")" "1"
check "تأكيد الهوية قبل الحزمة" "$(awk '/TARGET_MISMATCH/{a=NR} /public.canary/{b=NR} END{print (a<b)?"before":"after"}' "$TMP/lastwrap")" "before"
check "مفيش نداء سجل منفصل" "$(grep -c 'LOGWRITE' "$PSQL_LOG" || true)" "0"

echo "== F. فشل التنفيذ — رجوع، وصفر صف"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_EXEC_FAIL=1 STUB_ROWS=0 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "3"

echo "== G. اتنفذ ومش قادر أقرأ السجل"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_ROWVAL='' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "7"

echo "== H. الرجوع ساب صف — حالة تانية"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_EXEC_FAIL=1 STUB_ROWS=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "8"

echo "== N. إعادة تنفيذ حزمة متطبقة — رفض (5)، مش إعادة تطبيق صامتة"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_ALREADY=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "5"

echo "== O. dry run لحزمة هتفشل — بيفشل زي التنفيذ"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_DRY_FAIL=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "3"
echo "$OUT" | grep -q 'DRY RUN: FAILED' && echo "  PASS بيقول فشل" || { echo "  FAIL بيقول نجاح"; fail=1; }

echo "== P. dry run سليم — 0"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"

echo "== Q. مفيش جدول هوية — «مش قادر أتحقق» (6) مش «مش مسجّلة» (4)"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_IDENTITY='NO_IDENTITY_TABLE|copy|-|127.0.0.1|5432|postgres' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "6"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"

echo "== R. conn.sh بيحدد التوقّع — مستقل ولا لأ؟"
reset_log
cp "$TMP/repo/scripts/conn.sh" "$TMP/conn.bak"
printf 'export NAZRA_EXPECTED_TARGET=ref:testref0000000000000
' >> "$TMP/repo/scripts/conn.sh"
OUT=$(APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"
cp "$TMP/conn.bak" "$TMP/repo/scripts/conn.sh"

echo "== S. ملف expected_target مستقل عن البيئة — والتعارض بيرفض"
printf 'ref:testref0000000000000
' > "$TMP/repo/scripts/deploy/expected_target"
reset_log
OUT=$(env -u NAZRA_EXPECTED_TARGET APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (الملف لوحده)" "$RC" "0"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (تعارض)" "$RC" "4"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"
rm -f "$TMP/repo/scripts/deploy/expected_target"

echo "== T. تغيير هوية قائمة — لازم --replace"
reset_log
OUT=$(bash "$TMP/repo/scripts/deploy/register_target.sh" --ref otherref000000000000 --environment copy --confirm otherref000000000000 2>&1); RC=$?
check "exit code (بلا replace)" "$RC" "2"
reset_log
OUT=$(bash "$TMP/repo/scripts/deploy/register_target.sh" --ref otherref000000000000 --environment copy --confirm otherref000000000000 --replace testref0000000000000 2>&1); RC=$?
check "exit code (مع replace)" "$RC" "0"

echo "== V. dry run: النجاح مربوط بالمحاولة والنتيجة النهائية"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_DRY_NOREACH=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (مفيش إثبات وصول لآخر الحزمة)" "$RC" "3"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_DRY_EXIT0=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (كود خروج صفري)" "$RC" "3"

echo "== W. تنفيذ متزامن: انتهاك القيد الفريد = نفس حالة «متطبقة» (5)"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_DUPKEY=1 STUB_ROWS=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "5"

echo "== X. سطر غير صالح في expected_target — رفض قبل أي اتصال"
printf 'ref:not-a-valid-ref\n' > "$TMP/repo/scripts/deploy/expected_target"
reset_log
OUT=$(APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"
rm -f "$TMP/repo/scripts/deploy/expected_target"

echo "== Y. حماية السجل مش قائمة بعد التنفيذ — مفيش تقرير نجاح"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_TRIGGERS=2 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "7"
echo "$OUT" | grep -q 'AUDIT PROTECTION MISSING' && echo "  PASS رسالة صريحة" || { echo "  FAIL مفيش رسالة"; fail=1; }

echo "== AA. بصمة كتالوج غير صالحة — رفض قبل التنفيذ (الرانر نفسه)"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_SIG_INVALID=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "2"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"

echo "== I. الباب القديم apply_package.sh — نفس البوابات"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:otherref000000000000 bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code (وجهة غلط)" "$RC" "4"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"
reset_log
OUT=$(env -u NAZRA_EXPECTED_TARGET bash "$TMP/repo/scripts/deploy/apply_package.sh" "$TMP/pkg.sql" 2>&1); RC=$?
check "exit code (بلا هاش)" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== K. حقن في NAZRA_EXPECTED_TARGET — رفض قبل أي اتصال"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET="ref:x'; drop table public.canary; --" APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "4"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== L. حقن في --ref عند التسجيل — رفض قبل أي اتصال"
reset_log
OUT=$(bash "$TMP/repo/scripts/deploy/register_target.sh" --ref "x'; drop table public.canary; --" --environment copy --confirm "x'; drop table public.canary; --" 2>&1); RC=$?
check "exit code" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== M. ref قصير/بشكل غلط — رفض قبل أي اتصال"
reset_log
OUT=$(bash "$TMP/repo/scripts/deploy/register_target.sh" --ref testref --environment copy --confirm testref 2>&1); RC=$?
check "exit code" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== U. اسم القاعدة مش جزء من المقارنة (فحص ثابت على ملفات القرار)"
check "target_assert.sql بلا current_database" "$(grep -c 'current_database' "$TMP/repo/scripts/deploy/target_assert.sql" || true)" "0"
check "target_guard.sh بلا current_database" "$(grep -c 'current_database' "$TMP/repo/scripts/deploy/target_guard.sh" || true)" "0"

echo "== Z1. نطاق الحزمة: أمر psql بيخرج من الاتصال — رفض قبل أي اتصال"
printf '\\connect otherdb\ninsert into public.canary values (3);\n' > "$TMP/pkg-scope.sql"
SCSHA=$(sha256sum "$TMP/pkg-scope.sql" | cut -d' ' -f1)
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg-scope.sql" "$SCSHA" 2>&1); RC=$?
check "exit code (\\connect)" "$RC" "2"
check "نداءات psql (ولا اتصال)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"

echo "== Z2. نطاق الحزمة: برنامج على السيرفر · اتصال تاني · هوية تانية"
for pat in "copy public.canary from program 'id';" "select dblink_connect('x');" "set role postgres;" "\\! id"; do
  printf '%s\n' "$pat" > "$TMP/pkg-scope.sql"
  SCSHA=$(sha256sum "$TMP/pkg-scope.sql" | cut -d' ' -f1)
  reset_log
  OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg-scope.sql" "$SCSHA" 2>&1); RC=$?
  check "exit code ($pat)" "$RC" "2"
  check "صفر اتصال ($pat)" "$(wc -l < "$PSQL_LOG" | tr -d ' ')" "0"
done

echo "== Z4. المحتوى المثبت: تعديل بعد الفحص — رفض (2)، ومفيش تنفيذ"
mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/sha256sum" <<'FAKE'
#!/usr/bin/env bash
/usr/bin/sha256sum "$@"
# بتحاكي تبديل المحتوى بعد الفحص: بتعدّل الملف اللي اتحسبت بصمته.
for a in "$@"; do
  case "$a" in -*) continue ;; esac
  # ملفات السياسة والسكربتات ما تتلمسش: المزيّف هنا بيمثل تبديل محتوى الحزمة بس.
  case "$a" in */scripts/*) continue ;; esac
  [ -f "$a" ] || continue
  chmod u+w "$a" 2>/dev/null && printf 'drop table public.canary;\n' >> "$a"
done
FAKE
chmod +x "$TMP/fakebin/sha256sum"
reset_log
OUT=$(PATH="$TMP/fakebin:$PATH" NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "2"
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"
check "اللفافة ما اتبنتش" "$([ -f "$TMP/lastwrap" ] && echo yes || echo no)" "no"

echo "== Z6. مفيش فحص نصي لتحكم المعاملة: الحزمة بتتنفذ في DO، والقاعدة هي اللي بترفض"
printf 'insert into public.canary default values;\ncommit;\n' > "$TMP/pkgTxn.sql"
SHA_TX=$(sha256sum "$TMP/pkgTxn.sql" | cut -d' ' -f1)
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkgTxn.sql" "$SHA_TX" 2>&1); RC=$?
check "exit code (مش مرفوض قبل الاتصال)" "$RC" "0"
check "اللفافة بتغلّف الحزمة في DO/EXECUTE" "$(grep -c 'do \$nazra_pkg\$ declare' "$TMP/lastwrap")" "1"
check "نص الحزمة جوّه اللفافة زي ما هو" "$(grep -c '^commit;' "$TMP/lastwrap")" "1"

echo "== Z7. ملف سياسة اتغيّر بين البصمة والقراءة — رفض قبل التشغيل"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_TAMPER=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "2"
echo "$OUT" | grep -q 'REFUSED (policy)' && echo "  PASS الرسالة بتقول سياسة" || { echo "  FAIL رسالة غلط"; echo "$OUT" | head -4; fail=1; }
check "صفر تنفيذ" "$(grep -c '^EXEC' "$PSQL_LOG" || true)" "0"

echo "== Z8. إثبات الـcheckout: رأس صح يعدّي، ورأس غلط يفشل"
PROOF="$TMP/repo/scripts/deploy/checkout_proof.sh"
git init -q "$TMP/gitrepo" 2>/dev/null && ( cd "$TMP/gitrepo" && git config user.email t@t && git config user.name t && echo x > a && git add a && git commit -qm one ) 2>/dev/null
GOOD=$(git -C "$TMP/gitrepo" rev-parse HEAD 2>/dev/null)
OUT=$(bash "$PROOF" "$GOOD" "$TMP/gitrepo" 2>&1); RC=$?
check "exit code (رأس صح)" "$RC" "0"
OUT=$(bash "$PROOF" "0000000000000000000000000000000000000000" "$TMP/gitrepo" 2>&1); RC=$?
check "exit code (رأس غلط)" "$RC" "2"
echo "$OUT" | grep -q 'مش نفس الشجرة' && echo "  PASS رسالة الرأس الغلط" || { echo "  FAIL مفيش رسالة"; fail=1; }
OUT=$(env -u NAZRA_EXPECTED_HEAD bash "$PROOF" "" "$TMP/gitrepo" 2>&1); RC=$?
check "exit code (مفيش رأس معلن)" "$RC" "2"
OUT=$(env PATH=/nonexistent /bin/bash "$PROOF" "$GOOD" "$TMP/gitrepo" 2>&1); RC=$?
check "exit code (git مش متاح)" "$RC" "2"
echo "$OUT" | grep -q 'git مش متاح' && echo "  PASS فشل صريح بلا git" || { echo "  FAIL عدّى بلا git"; fail=1; }

echo "== Z10. جسم مابدا أصلًا — 17 (مش 3 ومش 7)"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_NOBODY=1 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "17"
echo "$OUT" | grep -q 'REFUSED BEFORE THE BODY' && echo "  PASS الرسالة بتقول الجسم مابدا" || { echo "  FAIL رسالة غلط"; fail=1; }

echo "== Z9. فشل وحالة السجل مش مقروءة — 16 مش 7 (7 معناها «اتنفذ»)"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 STUB_EXEC_FAIL=1 STUB_ROWS='?' APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "16"
echo "$OUT" | grep -q 'مش 7' && echo "  PASS الرسالة بتفرّق بين الحالتين" || { echo "  FAIL مفيش تفريق"; fail=1; }

echo "== Z5. حد المعاملة من الرانر: BEGIN/COMMIT في اللفافة، وpsql بلا --single-transaction"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
check "أول سطر في اللفافة" "$(head -1 "$TMP/lastwrap")" "BEGIN;"
check "آخر سطر في اللفافة" "$(tail -1 "$TMP/lastwrap")" "COMMIT;"
check "فحص الحد في اللفافة" "$(grep -c 'TRANSACTION_BOUNDARY' "$TMP/lastwrap")" "1"
check "psql بلا --single-transaction" "$(grep -c -- '--single-transaction' "$PSQL_LOG" || true)" "0"

echo "== Z3. سطر السجل بيتقارن بالوجهة المعتمدة جوه المعاملة وقبل التثبيت"
reset_log
OUT=$(NAZRA_EXPECTED_TARGET=ref:testref0000000000000 APPLY=1 bash "$RUN" "$TMP/pkg.sql" "$SHA" 2>&1); RC=$?
check "exit code" "$RC" "0"
check "فحص الوجهة في اللفافة" "$(grep -c 'TARGET_LOG_MISMATCH' "$TMP/lastwrap")" "1"
check "الفحص بعد سطر السجل" "$(awk '/insert into public.migration_log/{a=NR} /TARGET_LOG_MISMATCH/{b=NR} END{print (a&&b&&a<b)?"after":"wrong"}' "$TMP/lastwrap")" "after"
check "المقارنة بالوجهة المعتمدة" "$(grep -c "distinct from 'testref0000000000000'" "$TMP/lastwrap")" "1"

echo
if [ "$fail" -ne 0 ]; then
  echo "--- تشخيص: نداءات psql المسجلة ---"; cat "$PSQL_LOG"
  echo "--- تشخيص: اللفافة الأخيرة (أول ٢٥ سطر) ---"; [ -f "$TMP/lastwrap" ] && head -25 "$TMP/lastwrap"
  echo "RESULT: FAIL"; exit 1
fi
echo "RESULT: PASS"; exit 0
