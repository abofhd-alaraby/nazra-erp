#!/usr/bin/env bash
# Apply one rollback file from this repository only when its single transaction wrapper is valid.
set -uo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: apply_rollback.sh supabase/rollbacks/<file.sql>" >&2
  exit 2
fi

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P) || exit 2
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd -P) || exit 2
PARSER="$SCRIPT_DIR/rollback_transaction_boundary.py"
INPUT_FILE=$1

[ -f "$INPUT_FILE" ] || { echo "REFUSED: rollback file not found" >&2; exit 2; }
FILE=$(realpath -- "$INPUT_FILE") || { echo "REFUSED: could not resolve rollback path" >&2; exit 2; }
case "$FILE" in
  "$REPO_ROOT"/supabase/rollbacks/*.sql) ;;
  *) echo "REFUSED: file must be under supabase/rollbacks in this repository" >&2; exit 2 ;;
esac

if ! python3 "$PARSER" --wrapped "$FILE" >/dev/null 2>&1; then
  echo "REFUSED: rollback file must have one leading BEGIN; and one final COMMIT; or ROLLBACK;, with no other top-level transaction controls" >&2
  exit 2
fi
if [ -z "${DB_URL:-}" ]; then
  echo "REFUSED: DB_URL is required" >&2
  exit 2
fi
if ! command -v psql >/dev/null 2>&1; then
  echo "REFUSED: psql is not available" >&2
  exit 2
fi

exec psql "$DB_URL" -v ON_ERROR_STOP=1 -f "$FILE"
