#!/usr/bin/env bash
# run_package.sh — the only way a package reaches the published database.
#
#   APPLY=1 ./run_package.sh <file.sql> <expected_sha256> [<function_regex_for_signature>]
#   ./run_package.sh <file.sql> <expected_sha256>          # dry run (default): always rolls back
#
# Why it exists: on 2026-12-28 a dry run leaked into production. psql exited on an error before its
# rollback ran, and the transaction-mode pooler kept the transaction open on the server connection.
#
# Guarantees:
#   0. the connection must be the target you meant: NAZRA_EXPECTED_TARGET is required
#      and compared against what the database says it is (deployment_identity +
#      inet_server_addr/port, read on a read-only connection). Wrong or undeclared
#      target -> exit 4 before the backup gate and before any statement that writes.
#      A non-empty PGHOST is not a target; it is only an address.
#   1. no expected hash -> no execution
#   2. hash mismatch -> stops before opening a connection
#   3. the package must be plain SQL (no begin/commit) — the runner owns the transaction
#   4. psql --single-transaction -v ON_ERROR_STOP=1: any error in ANY statement rolls the whole
#      transaction back and psql exits non-zero. Judgement is on the exit code, not on :ERROR
#      (which only reflects the last statement).
#   5. D-422: no run without a successful backup newer than the last schema change and < 24h old
#   6. the claim after a failure is exactly what was measured: "catalog signature unchanged"
#      covering functions, tables/columns, constraints, triggers, policies, types, RLS flags
set -uo pipefail
FILE="${1:?usage: run_package.sh <file.sql> <expected_sha256> [fn_regex]}"
EXPECT="${2:?expected sha256 is required - no hash, no execution}"
PAT="${3:-^(__none__)$}"

[ -f "$FILE" ] || { echo "FAIL: $FILE not found"; exit 2; }
ACTUAL=$(sha256sum "$FILE" | cut -d' ' -f1)
if [ "$ACTUAL" != "$EXPECT" ]; then
  echo "FAIL: sha256 mismatch — not connecting."
  echo "  expected: $EXPECT"
  echo "  actual  : $ACTUAL"
  exit 2
fi

# A package must be plain SQL: the runner owns the transaction. -i: case-insensitive,
# because BEGIN;/COMMIT; in upper case is just as fatal as lower case.
if grep -Eqi '^[[:space:]]*(begin|start[[:space:]]+transaction|commit|abort|rollback)[[:space:]]*;' "$FILE"; then
  echo "FAIL: package contains transaction control (begin/commit/rollback). Remove it — the runner owns the transaction."
  grep -Eni '^[[:space:]]*(begin|start[[:space:]]+transaction|commit|abort|rollback)[[:space:]]*;' "$FILE" | head -5
  exit 2
fi

HERE=$(cd "$(dirname "$0")" && pwd)
# البصمة بوابة مش زينة: من غير ملف البصمة مفيش قياس، ومن غير قياس مفيش ادعاء.
# (اتقاست 2026-12-31: الملف كان ناقص، فSIG طلعت فاضية والرانر قال OK.)
if [ ! -f "$HERE/signature.sql" ]; then
  echo "FAIL: scripts/deploy/signature.sql مش موجود — بوابة التوقيع مش قادرة تقيس. مش هننفذ بلا قياس."
  exit 2
fi
if [ ! -f "$HERE/../conn.sh" ]; then
  echo "FAIL: conn.sh مش موجود — انسخه من conn.sh.example:"
  echo "      cp scripts/conn.sh.example scripts/conn.sh && chmod 600 scripts/conn.sh"
  echo "      (conn.sh مش في الريبو لأنه فيه بيانات اتصال.)"
  exit 2
fi
. "$HERE/../conn.sh"
# 5432 إجباري. مفيش fallback للـpooler: الـpooler في وضع transaction بيسيب المعاملة مفتوحة
# على السيرفر بعد ما العميل يموت — وده بالظبط اللي الحادثة الأصلية كانت عنده.
export PGPORT=5432
PSQL=${PSQL_BIN:-/usr/bin/psql}   # PSQL_BIN: for the refusal tests only (stub psql)
if [ -z "${PGHOST:-}" ]; then
  echo "REFUSED: PGHOST فاضي بعد conn.sh — مش عارف أنا متصل بمين، فمش هنفذ."
  exit 4
fi

# بوابة الوجهة: «فيه PGHOST» مش هوية. المقارنة بتحصل هنا — قبل بوابة النسخة
# الاحتياطية وقبل أي جملة ممكن تكتب — على اتصال للقراءة فقط.
. "$HERE/target_guard.sh"
target_guard_assert
if ! $PSQL -X -At -c 'select 1' >/dev/null 2>&1; then
  echo "REFUSED: الاتصال المباشر على 5432 فشل. مش هنبادل ضمان الرجوع بالسهولة — جرّب بعد شوية."
  exit 4
fi

# D-422: no run without a successful backup newer than the last schema change and < 24h old.
GATE=$($PSQL -X -At -f "$HERE/backup_gate.sql" 2>&1 | tail -1)
case "$GATE" in
  OK\|*) : ;;
  *) echo "REFUSED (D-422): $GATE"
     echo "  اعمل نسخة احتياطية ناجحة الأول، وبعدها أعد المحاولة."
     exit 4 ;;
esac

# Catalog signature: what the claim covers is what is measured.
CATSIG_SQL="
select md5(string_agg(x, '|' order by x)) from (
  select 'F:'||p.proname||':'||md5(p.prosrc) x
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
  union all
  select 'C:'||c.relname||':'||c.relkind::text||':'||c.relrowsecurity::text||':'||c.relforcerowsecurity::text
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relkind in ('r','v','m','p','f')
  union all
  select 'A:'||c.relname||'.'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull::text||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),'')
    from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace
    left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum
   where n.nspname='public' and a.attnum>0 and not a.attisdropped and c.relkind in ('r','v','m','p','f')
  union all
  select 'T:'||t.tgname||':'||t.tgrelid::regclass::text||':'||t.tgenabled::text
    from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and not t.tgisinternal
  union all
  select 'P:'||pol.polname||':'||pol.polrelid::regclass::text||':'||pol.polcmd::text||':'||coalesce(pg_get_expr(pol.polqual,pol.polrelid),'')||':'||coalesce(pg_get_expr(pol.polwithcheck,pol.polrelid),'')
    from pg_policy pol join pg_class c on c.oid=pol.polrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public'
  union all
  select 'K:'||con.conname||':'||con.conrelid::regclass::text||':'||pg_get_constraintdef(con.oid)
    from pg_constraint con join pg_class c on c.oid=con.conrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public'
  union all
  select 'Y:'||t.typname||':'||t.typtype::text
    from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='public'
) s"

BEFORE=$($PSQL -X -At -c "$CATSIG_SQL")

if [ "${APPLY:-0}" = "1" ]; then
  OUT=$($PSQL -X -At --single-transaction -v ON_ERROR_STOP=1 -f "$FILE" 2>&1); RC=$?
else
  # dry run: same package, plus a deliberate error at the end so the whole transaction rolls back.
  WRAP=$(mktemp)
  cat "$FILE" > "$WRAP"
  printf '\ndo $$ begin raise exception %s; end $$;\n' "'DRYRUN_ROLLBACK'" >> "$WRAP"
  OUT=$($PSQL -X -At --single-transaction -v ON_ERROR_STOP=1 -f "$WRAP" 2>&1); RC=$?
  rm -f "$WRAP"
fi

AFTER=$($PSQL -X -At -c "$CATSIG_SQL")

if [ "${APPLY:-0}" != "1" ]; then
  echo "DRY RUN: rolled back, nothing committed, no migration_log row."
  echo "  catalog before  : $BEFORE"
  echo "  catalog after   : $AFTER"
  [ "$BEFORE" = "$AFTER" ] && echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): YES" \
                           || echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): NO"
  echo "$OUT" | grep -Ei 'error|exception' | head -10
  exit 0
fi

if [ $RC -ne 0 ]; then
  echo "RESULT: FAILED (psql exit $RC) — package rolled back."
  echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): $([ "$BEFORE" = "$AFTER" ] && echo YES || echo NO)"
  echo "$OUT" | tail -20
  exit 3
fi

SIG=$($PSQL -X -At -v pat="$PAT" -f "$HERE/signature.sql" 2>&1 | grep '^SIG_' | tr '\n' ' ')
NAME=$(basename "$FILE" .sql)
# الوجهة (target_ref/target_host) وenvironment مش بيتكتبوا هنا: القاعدة بتولّدهم
# وقت الإدخال (تريجر migration_log_stamp). السطر ده بيسجل الحزمة والنيّة المتوقعة
# في note — وده الفرق بين «اللي كنت قاصده» و«اللي القاعدة قالت إنها هي».
SIG_NOTE="${SIG:-UNMEASURED}"
$PSQL -X -At -q -c "insert into migration_log (filename,file_sha256,file_lines,touched_objects,note) values ('$NAME','$ACTUAL',$(wc -l < "$FILE"),'{}','run_package.sh v4: expected_target=$TG_EXPECTED observed_ref=$TG_REF observed_env=$TG_ENV expected=$EXPECT computed=$ACTUAL before_catalog=$BEFORE after_catalog=$AFTER signature=[$SIG_NOTE]') on conflict (filename,file_sha256) do nothing" >/dev/null

# نمط دوال مطلوب ونتيجة فاضية = القياس مش حاصل. الصف اتكتب بصراحة UNMEASURED،
# والأمر بيسقط: «تم» بلا قياس هو بالظبط اللي البوابة دي موجودة تمنعه.
if [ "$PAT" != "^(__none__)$" ] && [ -z "$SIG" ]; then
  echo "RESULT: FAILED (signature) — الحزمة اتنفذت، ومفيش دالة طابقت النمط '$PAT'."
  echo "  التوقيع مش مقاس، والسجل مكتوب signature=[UNMEASURED]. راجع النمط قبل أي ادعاء."
  exit 3
fi

echo "RESULT: OK"
echo "  target          : expected=$TG_EXPECTED observed_ref=$TG_REF observed_host=$TG_ADDR:$TG_PORT db=$TG_DB"
echo "  expected sha256 : $EXPECT"
echo "  computed sha256 : $ACTUAL"
echo "  catalog before  : $BEFORE"
echo "  catalog after   : $AFTER"
echo "  signature       : $SIG"
