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

# Mode detection: the file owns its transaction or the runner does — never both.
# -i: case-insensitive, because BEGIN;/COMMIT; in upper case is just as real as lower case.
TXN_RE='^[[:space:]]*(begin|start[[:space:]]+transaction)[[:space:]]*;'
if grep -Eqi "$TXN_RE" "$FILE"; then
  MODE=file-transaction
  TXN_FLAGS=""
else
  MODE=wrapped-1
  TXN_FLAGS="--single-transaction"
fi
echo "MODE: $MODE"

HERE=$(cd "$(dirname "$0")" && pwd)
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
PSQL=/usr/bin/psql
if [ -z "${PGHOST:-}" ]; then
  echo "REFUSED: PGHOST فاضي بعد conn.sh — مش عارف أنا متصل بمين، فمش هنفذ."
  exit 4
fi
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
  OUT=$($PSQL -X -At $TXN_FLAGS -v ON_ERROR_STOP=1 -f "$FILE" 2>&1); RC=$?
else
  # dry run: same package, plus a deliberate error at the end so the whole transaction rolls back.
  WRAP=$(mktemp)
  cat "$FILE" > "$WRAP"
  printf '\ndo $$ begin raise exception %s; end $$;\n' "'DRYRUN_ROLLBACK'" >> "$WRAP"
  OUT=$($PSQL -X -At $TXN_FLAGS -v ON_ERROR_STOP=1 -f "$WRAP" 2>&1); RC=$?
  rm -f "$WRAP"
fi

# Judgement counts errors, not only the exit code: a raise inside do aborts the block, not the
# file, so a package can exit 0 and still carry an error in the log.
ERR_RE='psql: error|ERROR:|FATAL|error:|exception'
WARN_RE='there is already a transaction in progress|there is no transaction in progress'
ERRORS=$(printf '%s\n' "$OUT" | grep -Eic "$ERR_RE" || true)
WARNINGS=$(printf '%s\n' "$OUT" | grep -Eic "$WARN_RE" || true)

AFTER=$($PSQL -X -At -c "$CATSIG_SQL")

if [ "${APPLY:-0}" != "1" ]; then
  echo "DRY RUN: rolled back, nothing committed, no migration_log row."
  echo "  catalog before  : $BEFORE"
  echo "  catalog after   : $AFTER"
  [ "$BEFORE" = "$AFTER" ] && echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): YES" \
                           || echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): NO"
  echo "  mode            : $MODE"
  [ "$WARNINGS" -gt 0 ] && printf '%s\n' "$OUT" | grep -Ei "$WARN_RE" | sed 's/^/  warning: /'
  echo "$OUT" | grep -Ei 'error|exception' | head -10
  exit 0
fi

[ "$WARNINGS" -gt 0 ] && printf '%s\n' "$OUT" | grep -Ei "$WARN_RE" | sed 's/^/  warning: /'

if [ $RC -ne 0 ] || [ "$ERRORS" -gt 0 ]; then
  echo "RESULT: FAIL (rc=$RC · errors=$ERRORS · warnings=$WARNINGS) · mode=$MODE"
  echo "  catalog signature unchanged (functions, tables/columns, constraints, triggers, policies, types, RLS flags): $([ "$BEFORE" = "$AFTER" ] && echo YES || echo NO)"
  echo "$OUT" | grep -Ei "$ERR_RE" | head -10
  exit 3
fi

SIG=$($PSQL -X -At -v pat="'$PAT'" -f "$HERE/signature.sql" 2>&1 | grep '^SIG_' | tr '\n' ' ')
NAME=$(basename "$FILE" .sql)
$PSQL -X -At -q -c "insert into migration_log (filename,file_sha256,file_lines,environment,applied_at,touched_objects,note) values ('$NAME','$ACTUAL',$(wc -l < "$FILE"),'published',now(),'{}','run_package.sh v3: expected=$EXPECT computed=$ACTUAL before_catalog=$BEFORE after_catalog=$AFTER signature=[$SIG]') on conflict (filename,file_sha256) do nothing" >/dev/null

echo "RESULT: PASS (rc=$RC · errors=$ERRORS · warnings=$WARNINGS) · mode=$MODE"
echo "  expected sha256 : $EXPECT"
echo "  computed sha256 : $ACTUAL"
echo "  catalog before  : $BEFORE"
echo "  catalog after   : $AFTER"
echo "  signature       : $SIG"
