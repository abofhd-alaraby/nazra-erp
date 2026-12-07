#!/usr/bin/env bash
# FILE TYPE : runner. A thin wrapper. It checks the shipping file against ref_hashes.txt, then checks
#             that this session is the role that owns the function on the target, and only then runs
#             psql on the file itself. It carries no gate, no expected value of its own and no way to
#             change one from the command line: the gates are inside the shipping file.
# usage: apply_settlement.sh --file <shipping file> --ref <ref_hashes.txt> --database <name>
# exit:  0 applied
#        2 the file is not the reviewed one; psql was never called
#        4 the session is not the role that owns the function on the target; the apply was not run
#        5 the ownership pre-check could not be read; the apply was not run
#       64 usage
#        otherwise psql's own exit code
set -u
FILE=""; REF=""; DB=""
while [ $# -gt 0 ]; do
  case "$1" in
    --file) FILE="${2:-}"; shift 2 ;;
    --ref) REF="${2:-}"; shift 2 ;;
    --database) DB="${2:-}"; shift 2 ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; exit 64 ;;
  esac
done
[ -n "$FILE" ] && [ -n "$REF" ] && [ -n "$DB" ] || { printf 'usage: %s --file <shipping file> --ref <ref_hashes.txt> --database <name>\n' "$0" >&2; exit 64; }
say() { printf '%s\n' "$*"; }
ref() { awk -v k="$1" '$1==k { $1=""; sub(/^[ \t]+/,""); print; exit }' "$REF"; }
SH_REL="supabase/migrations/$(basename "$FILE")"
SH_SHA=$(sha256sum "$FILE" | cut -d' ' -f1); SH_MD5=$(md5sum "$FILE" | cut -d' ' -f1); SH_LINES=$(wc -l < "$FILE")
say "shipping file : $SH_REL"
say "                sha256 $SH_SHA"
say "                md5    $SH_MD5"
say "                lines  $SH_LINES"
say "ref file      : supabase/runner/$(basename "$REF")"
if [ "$SH_SHA" != "$(ref shipping_sha256)" ] || [ "$SH_MD5" != "$(ref shipping_md5)" ] || [ "$SH_LINES" != "$(ref shipping_lines)" ]; then
  say "STOP: the file offered is not the reviewed file (ref sha256 $(ref shipping_sha256), $(ref shipping_lines) lines)."
  say "psql was never called."
  exit 2
fi
say "check         : the file matches ref_hashes.txt on sha256, md5 and line count"

# The post-apply gate compares proacl as text, and the grantor written into that text is the role that
# owns the function. Run by any other role, a correct apply records a different grantor, the text
# differs, and the gate refuses an execution that was in fact correct. So the session is checked
# against the owner here, before the file is offered to psql, and the apply does not run if they differ.
SIG="public.is_approved_invoice(public.document_status,text)"
PRE=$(psql -X -At -v ON_ERROR_STOP=1 -d "$DB" -c "select current_user || '|' || coalesce((select pg_get_userbyid(p.proowner) from pg_proc p where p.oid = to_regprocedure('$SIG')), '')" 2>&1); PRC=$?
if [ "$PRC" -ne 0 ]; then
  say "ownership check: could not be read (psql exit $PRC)."
  say "STOP: the ownership pre-check did not answer, so the apply was not run."
  exit 5
fi
WHO=${PRE%%|*}; OWNER=${PRE#*|}
if [ -z "$OWNER" ]; then
  say "ownership check: no function of this signature on $DB; this session is $WHO, and the apply will create the function owned by $WHO."
else
  say "ownership check: this session is $WHO; the function on $DB is owned by $OWNER."
  if [ "$WHO" != "$OWNER" ]; then
    say "STOP: this session is $WHO and the function on $DB is owned by $OWNER."
    say "The post-apply gate compares proacl as text and the grantor in it is the owner, so this apply would be refused for a reason that is not about the file."
    say "The apply was not run."
    exit 4
  fi
fi

psql -X -1 -v ON_ERROR_STOP=1 -d "$DB" -f "$FILE"
RC=$?
say "psql exit     : $RC"
if [ "$RC" -ne 0 ]; then say "RESULT: REFUSED. File: $SH_REL (sha256 $SH_SHA, $SH_LINES lines)."; exit "$RC"; fi
say "RESULT: APPLIED. File: $SH_REL (sha256 $SH_SHA, $SH_LINES lines) on database $DB."
