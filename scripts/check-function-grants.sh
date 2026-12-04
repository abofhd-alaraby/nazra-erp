#!/usr/bin/env bash
# FIX-051 guard. Run after every migration: no function in public may be callable with the anon key
# (anon, directly or through PUBLIC), except trigger functions which PostgREST never exposes.
# Usage: DB_URL="postgres://..." scripts/check-function-grants.sh   (or PG* env vars)
set -euo pipefail
Q="select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.prokind in ('f','p') and p.prorettype <> 'trigger'::regtype
     and has_function_privilege('anon', p.oid, 'execute') order by 1"
if [ -n "${DB_URL:-}" ]; then OUT=$(psql "$DB_URL" -Atc "$Q"); else OUT=$(psql -Atc "$Q"); fi
if [ -n "$OUT" ]; then
  echo "FAIL: callable with the anon key:"; echo "$OUT"
  echo "Fix: revoke execute on function <name> from public, anon; grant execute to authenticated (or service_role)."
  exit 1
fi
echo "OK: no non-trigger function in public is callable by anon"
