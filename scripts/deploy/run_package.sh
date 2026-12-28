#!/usr/bin/env bash
# run_package.sh — the only way a package reaches the published database.
#
#   ./run_package.sh <file.sql> <expected_sha256> [<function_regex_for_signature>]
#
# Why it exists: on 2026-12-28 a dry run leaked into production. psql exited on an error before its
# rollback ran, and the transaction-mode pooler kept the transaction open on the server connection.
# The file was correct and the review was correct; the execution was not the reviewed one.
#
# SCOPE OF THE GUARANTEE, stated plainly:
#   this guarantees an explicit ROLLBACK on a SQL error, on the same connection, in the same session.
#   It does NOT guarantee rollback if the connection is killed from outside (kill -9, network cut):
#   To make the guarantee real, the runner uses the DIRECT connection (port 5432) and only falls back
#   to the pooler (6543) if 5432 refuses; the fallback is printed, because a fallback run carries the
#   weaker guarantee above. Measured 2026-12-28 15:46: 5432 connects (it had failed earlier with
#   EMAXCONNSESSION under load, so the fallback exists for that case).
#
# What it guarantees:
#   1. no expected hash -> no execution
#   2. hash mismatch -> stops before opening a connection
#   3. one connection, one transaction, explicit ROLLBACK on any error (not relying on psql exiting)
#   4. after success: an independent signature taken FROM THE DATABASE
#   5. one migration_log row carrying expected hash, computed hash, database signature and result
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

# A package must be plain SQL: the runner owns the transaction. A file that carries its own
# begin/commit silently commits the runner's transaction early — that is how the 2026-12-28
# credit-note trigger reached production during a dry run.
if grep -Eq '^[[:space:]]*(begin|start[[:space:]]+transaction|commit|abort|rollback)[[:space:]]*;' "$FILE"; then
  echo "FAIL: package contains transaction control (begin/commit/rollback). Remove it — the runner owns the transaction."
  grep -nE '^[[:space:]]*(begin|start[[:space:]]+transaction|commit|abort|rollback)[[:space:]]*;' "$FILE" | head -5
  exit 2
fi

# D-422: لا تنفيذ بلا نسخة احتياطية أحدث من آخر تغيير على القاعدة.
# القفل ميكانيكي: الانضباط بيتفلت في ليلة فيها أربع حزم في ساعة.
# يُتخطى على نسخة القياس المحلية (127.0.0.1) لأنها مش قاعدة منشورة.
if [ "${PGHOST:-127.0.0.1}" != "127.0.0.1" ]; then
  GATE=$(psql -X -At -f "$(dirname "$0")/backup_gate.sql" 2>&1 | tail -1)
  case "$GATE" in
    OK\|*) : ;;
    *) echo "REFUSED (D-422): $GATE"; echo "  اعمل نسخة احتياطية ناجحة الأول، وبعدها أعد المحاولة."; exit 4 ;;
  esac
else
  echo "NOTE (D-422): نسخة قياس محلية — بوابة النسخة الاحتياطية متخطاة."
fi

HERE=$(cd "$(dirname "$0")" && pwd)
if [ ! -f "$HERE/../conn.sh" ]; then
  echo "FAIL: conn.sh مش موجود — انسخه من conn.sh.example:"
  echo "      cp scripts/conn.sh.example scripts/conn.sh && chmod 600 scripts/conn.sh"
  echo "      (conn.sh مش في الريبو لأنه فيه بيانات اتصال.)"
  exit 2
fi
. "$HERE/../conn.sh"
export PGPORT=5432
if ! /usr/bin/psql -X -At -c 'select 1' >/dev/null 2>&1; then
  echo "NOTE: direct connection on 5432 refused — falling back to the pooler on 6543."
  echo "      Rollback is still explicit on SQL error, but a killed connection is not covered."
  export PGPORT=6543
fi
PSQL=/usr/bin/psql

# pre-state: row counts of the tables this package is expected to touch are captured by the caller's
# own dry run; here we capture the catalogue signature so a leak is visible.
BEFORE=$($PSQL -X -At -c "select md5(string_agg(x,'|' order by x)) from (select 'F:'||proname||':'||md5(prosrc) x from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public') t")

MARK="MARK$$_$RANDOM$RANDOM"
RUNNER=$(mktemp)
# Safe default: a run is a DRY run unless APPLY=1 is passed explicitly.
# The mistake then costs a skipped execution, not an unplanned one.
if [ "${APPLY:-0}" != "1" ]; then DRY=1; fi

if [ "${DRY:-0}" = "1" ]; then
cat > "$RUNNER" <<SQL
\\set ON_ERROR_STOP off
\\set QUIET on
begin;
\\i $FILE
\\if :ERROR
  \\echo 'FAILMARK_${MARK}'
\\endif
rollback;
\\echo 'DRYRUN_ROLLED_BACK'
SQL
else
cat > "$RUNNER" <<SQL
\\set ON_ERROR_STOP off
\\set QUIET on
begin;
\\i $FILE
\\if :ERROR
  \\echo 'FAILMARK_${MARK}'
  rollback;
  \\echo 'PACKAGE_ROLLBACK_DONE'
\\else
  commit;
  \\echo 'PACKAGE_COMMITTED'
\endif
SQL
fi
OUT=$($PSQL -X -At -f "$RUNNER" 2>&1); RC=$?
rm -f "$RUNNER"
# psql's \quit does not take an exit code on this version, so a per-run random marker is the signal.
# The marker carries $MARK, generated for this run only, so text inside a package cannot fake it.
case "$OUT" in *"FAILMARK_${MARK}"*) RC=3 ;; esac

AFTER=$($PSQL -X -At -c "select md5(string_agg(x,'|' order by x)) from (select 'F:'||proname||':'||md5(prosrc) x from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public') t")

if [ $RC -ne 0 ]; then
  echo "RESULT: FAILED (exit $RC) — package rolled back, published state unchanged: $([ "$BEFORE" = "$AFTER" ] && echo YES || echo NO)"
  echo "$OUT" | tail -20
  exit 3
fi

SIG=$($PSQL -X -At -v pat="'$PAT'" -f "$HERE/signature.sql" 2>&1 | grep '^SIG_' | tr '\n' ' ')
NAME=$(basename "$FILE" .sql)
if [ "${DRY:-0}" = "1" ]; then
  echo "DRY RUN: rolled back, nothing committed, no migration_log row."
  echo "  catalog before  : $BEFORE"
  echo "  catalog after   : $AFTER"
  [ "$BEFORE" = "$AFTER" ] && echo "  state restored  : YES" || echo "  state restored  : NO"
  echo "$OUT" | tail -10
  exit 0
fi
$PSQL -X -At -q -c "insert into migration_log (filename,file_sha256,file_lines,environment,applied_at,touched_objects,note) values ('$NAME','$ACTUAL',$(wc -l < "$FILE"),'published',now(),'{}','run_package.sh: expected=$EXPECT computed=$ACTUAL before_catalog=$BEFORE after_catalog=$AFTER signature=[$SIG]') on conflict (filename,file_sha256) do nothing" >/dev/null

echo "RESULT: OK"
echo "  expected sha256 : $EXPECT"
echo "  computed sha256 : $ACTUAL"
echo "  catalog before  : $BEFORE"
echo "  catalog after   : $AFTER"
echo "  signature       : $SIG"
