#!/usr/bin/env bash
# Concurrency test for public.next_doc_number() — Part B of
# document_numbering_concurrency_test.sql.
#
# Opens N parallel connections, each calling next_doc_number(TENANT, PREFIX, YEAR)
# in its own transaction, then checks that no two sessions got the same number.
#
# Safe on production data: the throwaway prefix ZZTEST is deleted at the end, and
# no document table is touched. A single transaction cannot prove this — parallel
# connections are the point of the test.
#
# Two things the connecting role needs, in addition to LOGIN:
#   * EXECUTE on public.next_doc_number(uuid, text, integer, integer)
#   * a row-visibility path to public.document_counters, which has RLS on with no
#     policy. The counting function is SECURITY DEFINER and works regardless, but
#     the checks and the cleanup below run as that role, so either run this script
#     as the table owner or add a temporary policy. Otherwise the counter rows are
#     invisible here and the cleanup silently deletes nothing.
#
#   DATABASE_URL='postgres://...' ./document_numbering_concurrency_test.sh
#
# Exit code 0 = pass.

set -euo pipefail

: "${DATABASE_URL:?set DATABASE_URL to the project connection string}"
N="${N:-12}"
PREFIX="${PREFIX:-ZZTEST}"
TENANT="${TENANT:-00000000-0000-0000-0000-0000000000b1}"
YEAR="${YEAR:-2026}"
OUT="$(mktemp -d)"

cleanup() {
  psql "$DATABASE_URL" -qtA -c \
    "with d as (delete from public.document_counters where prefix = '$PREFIX' returning 1) select count(*) from d;" 2>&1 | sed 's/^/cleanup rows deleted: /' || true
  rm -rf "$OUT"
}
trap cleanup EXIT

echo "running $N parallel next_doc_number('$TENANT', '$PREFIX', $YEAR) calls"
START=$(date +%s%3N)
for i in $(seq 1 "$N"); do
  # One statement per connection: psql runs it in its own implicit transaction,
  # so the row lock is held for exactly one real transaction and then committed.
  psql "$DATABASE_URL" -qtA -v ON_ERROR_STOP=1 \
    -c "select public.next_doc_number('$TENANT', '$PREFIX', $YEAR);" \
    >"$OUT/$i.out" 2>"$OUT/$i.err" &
done
wait
END=$(date +%s%3N)
ELAPSED=$((END - START))

fail=0
for i in $(seq 1 "$N"); do
  if [ -s "$OUT/$i.err" ]; then
    echo "session $i error: $(cat "$OUT/$i.err")"
    fail=1
  fi
done

mapfile -t VALUES < <(cat "$OUT"/*.out | sed '/^$/d' | sort)
CALLS=${#VALUES[@]}
DISTINCT=$(printf '%s\n' "${VALUES[@]}" | sort -u | wc -l | tr -d ' ')

echo "calls=$CALLS distinct=$DISTINCT elapsed_ms=$ELAPSED"
echo "values: $(printf '%s ' "${VALUES[@]}")"

if [ "$fail" -ne 0 ]; then
  echo "FAIL: a session errored"
  exit 1
fi

if [ "$CALLS" -ne "$N" ]; then
  echo "FAIL: expected $N values, got $CALLS"
  exit 1
fi

if [ "$DISTINCT" -ne "$N" ]; then
  echo "FAIL: duplicate numbers issued under concurrency ($DISTINCT distinct of $CALLS)"
  exit 1
fi

echo "counter row after the run:"
psql "$DATABASE_URL" -qtA -c \
  "select count(*), min(last_value), max(last_value) from public.document_counters where tenant_id = '$TENANT' and prefix = '$PREFIX';"

echo "PASS: $N concurrent calls, $N distinct numbers, no duplicates, ${ELAPSED}ms"
