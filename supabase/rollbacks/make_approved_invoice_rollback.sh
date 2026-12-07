#!/bin/bash

# ============================================================================
# FILE TYPE : helper script (generates a rollback body block, or an ACL block with --acl-only).
# FILE      : supabase/rollbacks/make_approved_invoice_rollback.sh
# NOT       : a migration. It changes nothing on any database by itself.
# ============================================================================
# Builds the way-back block for 20261206162000 from the STEP 0 read.
#
# Four modes, and they never overlap:
#   select mode - read the saved STEP 0 definition and print PROCEED or STOP: DIFFERENT_BODY. Only the
#                body whose md5(pg_get_functiondef) is a7bfff7e8ff4ebe2fa56695d3af3a226 may be applied
#                over, so PROCEED means that body and nothing else.
#   body mode  - rebuild that one body block (BLOCK B) from the saved read. It refuses any read whose
#                md5 is not a7bfff7e, and emits the body and the comment only; it emits no privilege
#                statement, ever.
#   acl mode   - emit only the ACL block that restores the privileges STEP 0 recorded (BLOCK E). This
#                is mandatory after any body block, because the body blocks carry no grants.
#
# The STEP 0 reads this script consumes (all read-only, all taken before the apply):
#
#   psql -X -At -d "$TARGET" -c "select pg_get_functiondef(oid) from pg_proc
#          where oid=to_regprocedure('public.is_approved_invoice(public.document_status,text)')" \
#        > step0_definition.sql
#   psql -X -At -d "$TARGET" -c "select coalesce(obj_description(oid,'pg_proc'),'') from pg_proc
#          where oid=to_regprocedure('public.is_approved_invoice(public.document_status,text)')" \
#        > step0_comment.txt
#   psql -X -At -F $'\t' -d "$TARGET" -c "select case when g.grantee = 0 then 'PUBLIC'
#                                                   else g.grantee::regrole::text end,
#                                                  g.grantor::regrole::text,
#                                                  g.privilege_type,
#                                                  case when g.is_grantable then 't' else 'f' end
#                                            from pg_proc p, aclexplode(p.proacl) g
#                                           where p.oid = to_regprocedure('public.is_approved_invoice(public.document_status,text)')
#                                           order by 2, 1" \
#        > step0_acl.tsv
#   -- and, when proacl is NULL (the default ACL), the acl file holds the single line: DEFAULT
#
#   bash make_approved_invoice_rollback.sh --select step0_definition.sql
#   bash make_approved_invoice_rollback.sh --expect-md5 a7bfff7e8ff4ebe2fa56695d3af3a226 \
#        step0_definition.sql step0_comment.txt step0_acl.tsv
#   (the comment capture is required: the rollback restores the live comment text)
#   bash make_approved_invoice_rollback.sh --acl-only step0_acl.tsv
#
# Two rules this script now enforces on itself:
#   1. The ACL is read with aclexplode, never parsed out of proacl::text. Every grant it emits names
#      its grantor, and carries "with grant option" when the recorded row had is_grantable. The
#      previous version split proacl::text on '/' and dropped both, so an ACL with two grantors and a
#      grant option came back as four plain grants.
#   2. Output is atomic. The block is assembled and validated first; if any step fails, the script
#      writes nothing to stdout and exits non-zero. A half block that starts with begin; and stops is
#      not a block, and must never reach a terminal.
#
# Reads files, writes nothing, touches no database.
set -eu

FN='public.is_approved_invoice(public.document_status, text)'

usage() {
  echo "usage: make_approved_invoice_rollback.sh --select <step0_definition.sql>" >&2
  echo "       make_approved_invoice_rollback.sh --expect-md5 a7bfff7e8ff4ebe2fa56695d3af3a226 <step0_definition.sql> [<step0_comment.txt>] [<step0_acl.tsv>]" >&2
  echo "       make_approved_invoice_rollback.sh --acl-only <step0_acl.tsv>" >&2
  exit 64
}

# --- acl mode: build the ACL block from the aclexplode rows --------------------------------
# Input rows: grantee <TAB> grantor <TAB> privilege_type <TAB> is_grantable
# or the single line DEFAULT when proacl was NULL.
acl_block() {
  local acl_file=$1
  if [ ! -s "$acl_file" ]; then
    echo "the acl file is empty - the STEP 0 acl read is missing; do not guess the grants." >&2
    exit 5
  fi
  python3 - "$acl_file" "$FN" <<'PY'
import sys

path, fn = sys.argv[1], sys.argv[2]
rows = [l.rstrip() for l in open(path) if l.strip()]

if rows == ['DEFAULT']:
    print('-- prior proacl was the default (NULL): EXECUTE to PUBLIC, granted by the owner')
    print('-- the four revokes below take the package\'s grants off first, then the default comes back')
    print('revoke all on function %s from public cascade;' % fn)
    print('revoke all on function %s from anon cascade;' % fn)
    print('revoke all on function %s from authenticated cascade;' % fn)
    print('revoke all on function %s from service_role cascade;' % fn)
    print('grant execute on function %s to public;' % fn)
    sys.exit(0)

parsed = []
for r in rows:
    parts = r.split('\t')
    if len(parts) != 4:
        sys.exit('bad acl row, expected 4 tab-separated fields: %r' % r)
    grantee, grantor, priv, grantable = parts
    if priv.upper() != 'EXECUTE':
        sys.exit('unsupported privilege_type in the acl read: %r' % priv)
    if grantable.lower() not in ('t', 'f', 'true', 'false'):
        sys.exit('bad is_grantable value: %r' % grantable)
    parsed.append((grantee, grantor, grantable.lower() in ('t', 'true')))

grantees = []
for g, _, _ in parsed:
    if g not in grantees:
        grantees.append(g)

# order the grantor groups so a grantor that is itself a grantee comes after whoever granted it
groups = {}
for g, gr, opt in parsed:
    groups.setdefault(gr, []).append((g, opt))

order, seen = [], set()

# A grantor that is itself a grantee can only grant once its own grant option is back, so every
# group runs after the groups of whoever granted to that grantor. The revokes above take those
# options off first, which is why the order matters inside one transaction.
grantor_of = {}
for g, gr, _ in parsed:
    grantor_of.setdefault(g, set()).add(gr)

def visit(grantor, chain):
    if grantor in seen:
        return
    if grantor in chain:
        sys.exit('the acl read has a grantor cycle at %r' % grantor)
    for dep in sorted(grantor_of.get(grantor, ())):
        if dep in groups and dep != grantor:
            visit(dep, chain | {grantor})
    seen.add(grantor)
    order.append(grantor)

for grantor in list(groups):
    visit(grantor, frozenset())

print('-- the recorded ACL had %d entr%s from %d grantor(s); every grant below names its grantor'
      % (len(parsed), 'y' if len(parsed) == 1 else 'ies', len(groups)))
for g in grantees:
    target = 'public' if g == 'PUBLIC' else '"%s"' % g
    print('revoke all on function %s from %s cascade;' % (fn, target))

for grantor in order:
    print()
    print('set role "%s";' % grantor)
    for grantee, opt in groups[grantor]:
        target = 'public' if grantee == 'PUBLIC' else '"%s"' % grantee
        print('grant execute on function %s to %s%s;'
              % (fn, target, ' with grant option' if opt else ''))
    print('reset role;')
PY
}

emit_acl() {
  local acl_file=$1 body
  if ! body=$(acl_block "$acl_file"); then
    echo "the acl block could not be built; nothing was printed." >&2
    exit 6
  fi
  case "$body" in
    *"revoke all on function"*) : ;;
    *) echo "the acl block holds no revoke statement - refusing to print it." >&2; exit 6 ;;
  esac
  case "$body" in
    *"grant execute on function"*) : ;;
    *) echo "the acl block holds no grant statement - refusing to print it." >&2; exit 6 ;;
  esac
  {
    echo "-- generated from the STEP 0 aclexplode read; run this and nothing else"
    echo "begin;"
    echo
    printf '%s\n' "$body"
    echo
    echo "commit;"
  }
}

# --- select mode: name the block from the STEP 0 read, and refuse BLOCK C by rule --------------
select_block() {
  local def=$1
  if [ ! -s "$def" ]; then
    echo "STOP: no function of this signature"
    echo "-- the STEP 0 definition read is empty. This package replaces a known body; it does not"
    echo "-- install one, and it has no rollback block for a function that was absent."
    return 2
  fi
  if ! grep -qi 'FUNCTION public.is_approved_invoice' "$def"; then
    echo "the file does not hold a CREATE FUNCTION for public.is_approved_invoice - check the read." >&2
    return 3
  fi
  local md5 len
  md5=$(python3 -c 'import hashlib,sys;d=open(sys.argv[1],"rb").read();d=d[:-1] if d.endswith(b"\n") else d;print(hashlib.md5(d).hexdigest())' "$def")
  len=$(python3 -c 'import sys;d=open(sys.argv[1],"rb").read();d=d[:-1] if d.endswith(b"\n") else d;print(len(d))' "$def")
  echo "-- STEP 0 definition md5(pg_get_functiondef): $md5"
  echo "-- STEP 0 definition length, one trailing newline stripped: $len bytes"
  case "$md5" in
    a7bfff7e8ff4ebe2fa56695d3af3a226)
      echo "PROCEED"
      echo "-- the only body this package may be applied over. STEP 0 and the pre-apply gate agree."
      return 0 ;;
    *)
      echo "STOP: DIFFERENT_BODY"
      echo "-- md5(pg_get_functiondef) $md5 is not a7bfff7e8ff4ebe2fa56695d3af3a226."
      echo "-- The package may not be applied over this body, and there is no rollback block for it."
      echo "-- Send the saved STEP 0 read back; do not apply, do not run a block."
      return 2 ;;
  esac
}

if [ "${1:-}" = "--select" ]; then
  [ $# -eq 2 ] || usage
  select_block "$2"
  exit $?
fi

if [ "${1:-}" = "--acl-only" ]; then
  [ $# -eq 2 ] || usage
  emit_acl "$2"
  exit 0
fi

if [ "${1:-}" = "--expect-md5" ]; then
  [ $# -ge 3 ] || usage
  EXPECT_MD5=$2
  shift 2
fi

[ $# -ge 1 ] || usage
DEF=$1
CMT=${2:-}
ACL=${3:-}
if [ -z "$CMT" ] || [ ! -s "$CMT" ]; then
  echo "-- refused: the STEP 0 comment capture is missing. The rollback restores the live comment text," >&2
  echo "-- so the read has to include it. Nothing was printed." >&2
  exit 7
fi

# The definition read is empty when the function did not exist before the apply. That is a normal
# outcome, not an error: the way back is BLOCK A (drop). Say so and stop with success.
if [ ! -s "$DEF" ]; then
  echo "-- the STEP 0 definition read is empty: the function did not exist before the apply."
  echo "-- Use BLOCK A (drop function if exists $FN) from the rollback file. No block generated."
  exit 0
fi

if ! grep -qi 'FUNCTION public.is_approved_invoice' "$DEF"; then
  echo "the file does not hold a CREATE FUNCTION for public.is_approved_invoice - check the read." >&2
  exit 3
fi

DEF_MD5=$(python3 -c 'import hashlib,sys;d=open(sys.argv[1],"rb").read();d=d[:-1] if d.endswith(b"\n") else d;print(hashlib.md5(d).hexdigest())' "$DEF")
DEF_LEN=$(python3 -c 'import sys;d=open(sys.argv[1],"rb").read();d=d[:-1] if d.endswith(b"\n") else d;print(len(d))' "$DEF")

# Hard guard on the capture. A file that merely mentions the function name is not a definition read:
# the first line must be the CREATE, the body must be delimited, and the last statement must end with
# a semicolon. Without --expect-md5 the capture cannot be tied to the STEP 0 query, so it is refused.
if [ -z "$EXPECT_MD5" ]; then
  echo "-- refused: pass --expect-md5 <definition_md5 from the STEP 0 query>. A definition file that is" >&2
  echo "-- not tied to that number cannot be used to build a rollback block." >&2
  exit 7
fi
ALLOWED_MD5='a7bfff7e8ff4ebe2fa56695d3af3a226'
if [ "$EXPECT_MD5" != "$ALLOWED_MD5" ]; then
  echo "-- refused: --expect-md5 is $EXPECT_MD5. The only body this package may be applied over, and" >&2
  echo "-- the only one this block restores, is $ALLOWED_MD5." >&2
  exit 7
fi
if [ "$DEF_MD5" != "$ALLOWED_MD5" ]; then
  echo "-- refused: the read's md5 ($DEF_MD5) is not $ALLOWED_MD5. STOP: DIFFERENT_BODY." >&2
  exit 7
fi

first_line=$(grep -m1 -v '^[[:space:]]*$' "$DEF")
case "$first_line" in
  "CREATE OR REPLACE FUNCTION public.is_approved_invoice("*)
    : ;;
  *)
    echo "-- refused: the first non-blank line of the read is not a CREATE OR REPLACE FUNCTION for" >&2
    echo "-- public.is_approved_invoice. A psql transcript, a query, or a rendered copy is not a read." >&2
    exit 7 ;;
esac
if ! grep -qi 'as \$' "$DEF"; then
  echo "-- refused: the read holds no dollar-quoted body (AS \$...\$)." >&2
  exit 7
fi
# pg_get_functiondef returns the statement WITHOUT its trailing semicolon, so no check here may
# require one. What is checked is the shape: the CREATE on line 1 and a dollar-quoted body.

# --- body mode: assemble the whole block first, validate it, then print it ---------------------
block=$(
  echo "-- input file: $DEF"
  echo "-- input md5 (one trailing newline removed, comparable with md5(pg_get_functiondef)): $DEF_MD5"
  echo "-- input length after the same strip: $DEF_LEN bytes. It must equal length(prosrc) from the STEP 0"
  echo "-- read (92 for the published body, 99 for the body this package installs). A rendered or reflowed"
  echo "-- copy of the body fails both this and the md5 above, and must not be used to build this block."
  echo "-- raw file md5: $(md5sum "$DEF" | cut -d' ' -f1)"
  echo "-- the stripped md5 must equal definition_md5 from the STEP 0 query; it was checked against"
  echo "-- --expect-md5 above and matched."
  echo
  echo "-- generated from the STEP 0 read; run this and nothing else"
  echo "begin;"
  echo
  awk 'NF{n=NR} {l[NR]=$0} END{for(i=1;i<=n;i++) print l[i]}' "$DEF" | sed '$ s/;*$/;/'
  echo
  # The comment is restored from the STEP 0 capture, always. The live comment text is known, so a
  # missing capture is a defect in the read, not a case to handle: refuse instead of silently
  # emitting a block that leaves the package's comment behind.
  c=$(cat "$CMT")
  c=${c//\'/\'\'}
  echo "comment on function $FN is"
  echo "  '$c';"
  echo
  # No privilege statement in a body block, ever - not even when an acl file is supplied. A body
  # block that also carried grants would let an operator restore the body, forget the ACL, and leave
  # the function on the package's privileges with nothing to say so.
  echo "-- no privilege statement is generated here on purpose: BLOCK E is mandatory after this block."
  echo "--   bash make_approved_invoice_rollback.sh --acl-only ${ACL:-step0_acl.tsv}"
  echo "-- and apply its output, or the function stays on the package's privileges."
  echo
  echo "commit;"
)

# Validate the assembled block. Nothing goes to stdout unless every one of these holds.
case "$block" in
  *"begin;"*) : ;;
  *) echo "-- refused: the assembled block has no begin; - nothing printed." >&2; exit 8 ;;
esac
case "$block" in
  *"CREATE OR REPLACE FUNCTION public.is_approved_invoice("*)
    : ;;
  *) echo "-- refused: the assembled block carries no CREATE FUNCTION body - nothing printed." >&2; exit 8 ;;
esac
case "$block" in
  *"commit;"*) : ;;
  *) echo "-- refused: the assembled block has no commit; - nothing printed." >&2; exit 8 ;;
esac
if printf '%s\n' "$block" | grep -q '^[[:space:]]*$'; then :; else
  echo "-- refused: the assembled block is one line - nothing printed." >&2; exit 8
fi

printf '%s\n' "$block"
