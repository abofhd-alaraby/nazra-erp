#!/usr/bin/env bash
# self-check.sh — static checks on files that ship. No database, no network, no writes.
#
# usage:
#   bash scripts/deploy/self-check.sh                 # the repo's default set
#   bash scripts/deploy/self-check.sh FILE [FILE...]  # any files, before delivery
#
# checks:
#   1. every CLOSING dollar-quote tag ($function$, $f$, $$) is followed by ';'
#      a missing ';' turns the next statement, or the end of the file, into a syntax error
#   2. no NOT VALID in any .sql file
#   3. no project ref, host, or connection string in a file that ships
#      the matched text is never printed — only file:line and the category
#   4. migration filenames: 14-digit prefix, no duplicates
#   6. a file that replaces public.save_invoice_with_items must name the live body md5 in its own
#      text, and the check prints that file's body md5 and length next to the live one.
#   7. an example file (*.example) may name a secret variable but must leave it empty
#   8. no psql meta-command (a line starting with a backslash) in a migration
#   9. rollback files are wrapped and use the documented apply_package.sh or direct psql -1 route;
#      the fixed fingerprint allowlist warns on 21 unchanged legacy rollbacks. run_package.sh
#      refuses rollback paths; migration deployment uses psql -1 per file.
#   5. who owns the transaction, for files under supabase/ only (a script under scripts/ is an
#      operator query read with psql -f, not a migration):
#        supabase/migrations/  docs/DEPLOYMENT_GUIDE.md runs one file per psql --single-transaction
#          -v ON_ERROR_STOP=1 call; psql owns that file's transaction. The CI supabase db reset
#          path builds a local validation database. Migrations carry no transaction control.
#        supabase/rollbacks/  use scripts/deploy/apply_rollback.sh. New/modified files have one
#          leading BEGIN; and one final COMMIT;/ROLLBACK;, with no other top-level transaction
#          controls. The fixed hash-pinned inventory reports 21 unchanged legacy files as warnings.
#          run_package.sh refuses this directory; apply_package.sh forwards to run_package.sh.
#        other DDL under supabase/  DDL ships only between BEGIN; and closing COMMIT;/ROLLBACK;.
#          A read script opens BEGIN;, carries SET TRANSACTION READ ONLY;, and closes ROLLBACK;.
#      sql-wrap-baseline.txt grandfathers the files that predate the rule, keyed by sha256.
#
# exit: 0 clean · 1 issues found · 2 nothing to check
set -uo pipefail
out=$(mktemp) || exit 2
trap 'rm -f "$out"' EXIT

files=("$@")
if [ ${#files[@]} -eq 0 ]; then
  mapfile -t files < <(ls -1 supabase/migrations/*.sql supabase/rollbacks/*.sql supabase/repairs/*.sql supabase/pending/*.sql \
    docs/DEPLOYMENT_GUIDE.md docs/deploy-target-guard.md docs/deployment/*.md \
    scripts/deploy/*.sh scripts/deploy/*.sql 2>/dev/null | sort)
fi
if [ ${#files[@]} -eq 0 ]; then printf 'nothing to check\n'; exit 2; fi

is_sql() { case "$1" in *.sql) return 0 ;; *) return 1 ;; esac; }

# 1) closing dollar-quote tag must terminate the statement
for f in "${files[@]}"; do
  is_sql "$f" || continue; [ -f "$f" ] || continue
  awk '
    /^[[:space:]]*\$[A-Za-z_0-9]*\$[[:space:]]*$/ {
      if (prev ~ /[Aa][Ss][[:space:]]*$/) { prev = ""; next }   # bare opening tag, not a closer
      pend = NR; ptag = $0; gsub(/[[:space:]]/, "", ptag); next
    }
    pend {
      if ($0 ~ /^[[:space:]]*;/)          { pend = 0; prev = ""; next }
      if ($0 ~ /^[[:space:]]*$/)          next
      printf "FAIL %s:%d closing %s is not followed by ;\n", FILENAME, pend, ptag
      pend = 0
    }
    $0 !~ /^[[:space:]]*$/ { prev = $0 }
    END { if (pend) printf "FAIL %s:%d closing %s at end of file is not followed by ;\n", FILENAME, pend, ptag }
  ' "$f" >> "$out"
done

# 2) NOT VALID
for f in "${files[@]}"; do
  is_sql "$f" || continue; [ -f "$f" ] || continue
  grep -n 'NOT VALID' "$f" 2>/dev/null | cut -d: -f1 | while read -r n; do
    printf 'FAIL %s:%s NOT VALID is not allowed\n' "$f" "$n"
  done >> "$out"
done

# 3) identity that must not ship
patterns=(
  'connection-string|postgres(ql)?://'
  'pooler|pooler\.'
  'project-host|[a-z0-9]{15,}\.supabase\.(co|in)'
  'supabase-domain|supabase\.co'
  'project-id-assignment|project_id[[:space:]]*=[[:space:]]*["'"'"'][a-z0-9]{10,}'
  'project-ref-assignment|PROJECT_REF[[:space:]]*=[[:space:]]*["'"'"']?[a-z0-9]{10,}'
)
for f in "${files[@]}"; do
  # an example file is instructions, not a shipped credential: the host in it is a placeholder.
  # what matters for it is rule 7, that no secret variable is filled in.
  case "$f" in *.example) continue ;; esac
  [ -f "$f" ] || continue
  for entry in "${patterns[@]}"; do
    name="${entry%%|*}"; rx="${entry#*|}"
    grep -n -E "$rx" "$f" 2>/dev/null | cut -d: -f1 | while read -r n; do
      printf 'FAIL %s:%s secret/identity category=%s (value not printed)\n' "$f" "$n" "$name"
    done >> "$out"
  done
done

# 4) migration filenames — only the files this run was given, so checking one file in /tmp does
#    not report on the whole repository. A full-repo run passes them all and sees them all.
mig=$(printf '%s\n' "${files[@]}" | grep -E '^supabase/migrations/.*\.sql$' || true)
if [ -n "$mig" ]; then
  printf '%s\n' "$mig" | xargs -n1 basename | sed 's/_.*//' | sort | uniq -d | while read -r d; do
    printf 'FAIL migration prefix duplicated: %s\n' "$d"
  done >> "$out"
  printf '%s\n' "$mig" | xargs -n1 basename | grep -v -E '^[0-9]{14}_' | while read -r b; do
    printf 'FAIL migration filename without a 14-digit prefix: %s\n' "$b"
  done >> "$out"
fi

# 5) who owns the transaction
#    a migration under supabase/migrations/ must carry none: the runner owns the transaction and a
#    BEGIN;/COMMIT; in the file commits the runner's transaction early.
#    every other .sql under supabase/ keeps the old rule: a file that ships DDL opens with BEGIN; ,
#    has a closing COMMIT; or ROLLBACK; , and runs no DDL after that closer; a read script has no
#    DDL and opens BEGIN; , carries SET TRANSACTION READ ONLY; and closes with ROLLBACK;.
#    Files listed with their current sha256 in sql-wrap-baseline.txt are grandfathered, and an
#    edited file loses the exemption.
basefile="$(dirname "$0")/sql-wrap-baseline.txt"
declare -A waived=()
if [ -f "$basefile" ]; then
  while read -r h p; do [ -n "${h:-}" ] && [ -n "${p:-}" ] && waived["$p"]="$h"; done < "$basefile"
fi
prune=0; [ $# -eq 0 ] && [ -f "$basefile" ] && prune=1
kept=$(mktemp) || exit 2
for f in "${files[@]}"; do
  is_sql "$f" || continue; [ -f "$f" ] || continue
  # a file under scripts/ is an operator query read with psql -f; forcing BEGIN;/ROLLBACK; around
  # it would break it, not protect it (backup_gate.sql returns its verdict as the last line).
  case "$f" in supabase/*) : ;; *) continue ;; esac
  h=$(sha256sum "$f" | cut -d' ' -f1)
  msgs=$(mktemp) || exit 2
  case "$f" in
    supabase/rollbacks/*)
      # Rollbacks use the stricter fingerprinted contract checked below in rule 9.
      rm -f "$msgs"
      continue
      ;;
    supabase/migrations/*)
      # the runner owns the transaction. a migration that opens or closes one of its own commits
      # the runner's transaction early - that is the incident the runner was born from.
      tx_line=$(grep -nEi '^[[:space:]]*(BEGIN|COMMIT|ROLLBACK|START[[:space:]]+TRANSACTION)[[:space:]]*;' "$f" | head -1 | cut -d: -f1)
      [ -n "$tx_line" ] && printf 'FAIL %s:%s transaction control in a migration - the runner owns the transaction, remove it\n' "$f" "$tx_line" >> "$msgs"
      ;;
    *)
      has_ddl=0; grep -qE '^[[:space:]]*(CREATE|DROP|ALTER)[[:space:]]' "$f" && has_ddl=1
      first=$(grep -vE '^[[:space:]]*(--|\\|$)' "$f" | head -1 | tr -d '[:space:]')
      closer_line=$(grep -nE '^[[:space:]]*(COMMIT|ROLLBACK);[[:space:]]*$' "$f" | tail -1 | cut -d: -f1)
      bad=0
      [ "$has_ddl" = 1 ] && [ "$first" != "BEGIN;" ] && bad=1
      [ -z "$closer_line" ] && bad=1
      # a read script: no DDL, so it opens BEGIN; , sets the transaction read only before any query,
      # and closes with ROLLBACK;
      if [ "$has_ddl" = 0 ]; then
        [ "$first" = "BEGIN;" ] || bad=1
        grep -qE '^[[:space:]]*SET[[:space:]]+TRANSACTION[[:space:]]+READ[[:space:]]+ONLY;[[:space:]]*$' "$f" || bad=1
        [ -n "$closer_line" ] && grep -qE '^[[:space:]]*ROLLBACK;[[:space:]]*$' "$f" || bad=1
      fi
      if [ -n "$closer_line" ]; then
        tail_from=$((closer_line + 1))
        if tail -n +"$tail_from" "$f" | grep -qE '^[[:space:]]*(CREATE|DROP|ALTER)[[:space:]]'; then bad=1; fi
      fi
      [ "$bad" = 1 ] || { rm -f "$msgs"; continue; }
      if [ "$has_ddl" = 1 ] && [ "$first" != "BEGIN;" ]; then
        printf 'FAIL %s:1 ships DDL but does not open with BEGIN;\n' "$f" >> "$msgs"
      fi
      if [ "$has_ddl" = 0 ]; then
        [ "$first" = "BEGIN;" ] || printf 'FAIL %s:1 a read script must open with BEGIN;\n' "$f" >> "$msgs"
        grep -qE '^[[:space:]]*SET[[:space:]]+TRANSACTION[[:space:]]+READ[[:space:]]+ONLY;[[:space:]]*$' "$f" \
          || printf 'FAIL %s:%s a read script must carry SET TRANSACTION READ ONLY; right after BEGIN;\n' "$f" "$(wc -l < "$f")" >> "$msgs"
        grep -qE '^[[:space:]]*ROLLBACK;[[:space:]]*$' "$f" \
          || printf 'FAIL %s:%s a read script must close with ROLLBACK;\n' "$f" "$(wc -l < "$f")" >> "$msgs"
      fi
      if [ -z "$closer_line" ]; then
        printf 'FAIL %s:%s no closing COMMIT; or ROLLBACK; anywhere in the file\n' "$f" "$(wc -l < "$f")" >> "$msgs"
      else
        tail -n +"$((closer_line + 1))" "$f" | grep -nE '^[[:space:]]*(CREATE|DROP|ALTER)[[:space:]]' | while IFS=: read -r n _; do
          printf 'FAIL %s:%s DDL after the closing statement at line %s\n' "$f" "$((closer_line + n))" "$closer_line"
        done >> "$msgs"
      fi
      ;;
  esac
  [ -s "$msgs" ] || { rm -f "$msgs"; continue; }
  if [ "${waived[$f]:-}" = "$h" ]; then
    printf '%s  %s\n' "$h" "$f" >> "$kept"
  else
    cat "$msgs" >> "$out"
  fi
  rm -f "$msgs"
done
if [ "$prune" = 1 ]; then
  before=$(grep -c . "$basefile" || true); after=$(grep -c . "$kept" || true)
  if [ "${before:-0}" != "${after:-0}" ]; then
    cp "$kept" "$basefile"
    printf 'BASELINE pruned=%d remaining=%d (files that now pass left the list)\n' \
      "$(( ${before:-0} - ${after:-0} ))" "${after:-0}" >> "$out"
  fi
fi
rm -f "$kept"

# 6) a file that replaces public.save_invoice_with_items must say which live body it started from
live_ref="$(dirname "$0")/live-save-invoice-with-items.reference.md"
live_md5=$(sed -n 's/.*md5=\([0-9a-f]\{32\}\).*/\1/p' "$live_ref" 2>/dev/null | head -1)
live_len=$(sed -n 's/.*len=\([0-9][0-9]*\).*/\1/p' "$live_ref" 2>/dev/null | head -1)
if [ -n "${live_md5:-}" ]; then
  for f in "${files[@]}"; do
    is_sql "$f" || continue; [ -f "$f" ] || continue
    grep -q 'CREATE OR REPLACE FUNCTION public\.save_invoice_with_items' "$f" || continue
    h=$(sha256sum "$f" | cut -d' ' -f1)
    [ "${waived[$f]:-}" = "$h" ] && continue
    read -r bmd5 blen < <(python3 - "$f" <<'PYEOF'
import hashlib, sys
t = open(sys.argv[1], encoding='utf-8').read()
try:
    i = t.index('CREATE OR REPLACE FUNCTION public.save_invoice_with_items')
    k = t.index('AS $function$', i) + len('AS $function$')
    j = t.index('$function$', k)
    b = t[k:j]
    print(hashlib.md5(b.encode()).hexdigest(), len(b))
except ValueError:
    print('-', '-')
PYEOF
)
    printf 'INFO %s save_invoice_with_items md5=%s len=%s | live md5=%s len=%s\n' \
      "$f" "$bmd5" "$blen" "$live_md5" "$live_len" >> "$out"
    grep -q "$live_md5" "$f" \
      || printf 'FAIL %s:1 replaces save_invoice_with_items without naming the live body md5 %s it was built from\n' "$f" "$live_md5" >> "$out"
  done
fi

# 7) an example file may name a secret variable but must leave it empty.
#    The risk is not the example; it is someone filling it in and committing it. The example file
#    exists to be copied, which makes it the one file a real value is most likely to land in.
secret_rx='^(PGPASSWORD|PGPASS|PGSERVICEKEY|KEY|TOKEN|SECRET|API_KEY)$'
for f in "${files[@]}"; do
  case "$f" in *.example) : ;; *) continue ;; esac
  [ -f "$f" ] || continue
  grep -nE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "$f" 2>/dev/null | while IFS= read -r line; do
    ln=${line%%:*}
    assign=${line#*:}
    name=$(printf '%s' "$assign" | sed -E 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/')
    val=$(printf '%s' "$assign" | sed -E 's/^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=//')
    printf '%s' "$name" | grep -qE "$secret_rx" || continue
    [ -z "$val" ] && continue
    printf 'FAIL %s:%s secret variable %s has a value in an example file\n' "$f" "$ln" "$name"
  done >> "$out"
done

# 8) no psql meta-commands in a migration.
#    A line starting with a backslash is a client command: psql accepts it, and every other tool
#    that applies the file does not. A migration that only psql can run is a migration that does
#    not run where the repository is built. (h08 shipped one and the database build stopped there.)
#    A doubled backslash at the start of a line is text, not a command, so it is not flagged.
for f in "${files[@]}"; do
  is_sql() { case "$1" in *.sql) return 0 ;; *) return 1 ;; esac; }
  is_sql "$f" || continue; [ -f "$f" ] || continue
  case "$f" in supabase/migrations/*) : ;; *) continue ;; esac
  grep -nE '^[[:space:]]*\\[^\\]' "$f" 2>/dev/null | cut -d: -f1 | while read -r n; do
    printf 'FAIL %s:%s psql meta-command in a migration (a line starting with a backslash)\n' "$f" "$n"
  done >> "$out"
done

# 9) rollback route and fixed legacy baseline. The fingerprint file is pinned as a whole so
#    this check cannot silently expand its allowlist. The helper ignores blank/comment/psql lines.
rollback_doc=docs/deploy-target-guard.md
migration_doc=docs/DEPLOYMENT_GUIDE.md
run_pkg=scripts/deploy/run_package.sh
apply_rb=scripts/deploy/apply_rollback.sh
boundary_parser=scripts/deploy/rollback_transaction_boundary.py
rollback_baseline=scripts/deploy/rollback-unwrapped-baseline.txt
expected_baseline_sha256=21a03f9c5642f2b87808ee9f44b60a1b8ea2791541947246468210184949a1c5
if [ ! -f "$rollback_doc" ]; then
  printf 'FAIL %s:1 missing rollback transaction-route document\n' "$rollback_doc" >> "$out"
else
  for marker in '`supabase/rollbacks/*.sql`' '`scripts/deploy/apply_rollback.sh`' '`scripts/deploy/run_package.sh`' '`apply_package.sh`' 'psql -v ON_ERROR_STOP=1 -f "$FILE"'; do
    grep -Fq "$marker" "$rollback_doc" \
      || printf 'FAIL %s:1 rollback route is missing documented marker %s\n' "$rollback_doc" "$marker" >> "$out"
  done
fi
if [ ! -f "$migration_doc" ] || ! grep -Fq 'psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 -f "$f"' "$migration_doc"; then
  printf 'FAIL %s:1 migration route must document per-file psql --single-transaction with ON_ERROR_STOP\n' "$migration_doc" >> "$out"
fi
if [ ! -f "$run_pkg" ] || ! grep -Fq 'REFUSED: paths under supabase/rollbacks must use scripts/deploy/apply_rollback.sh, not run_package.sh.' "$run_pkg"; then
  printf 'FAIL %s:1 run_package must explicitly refuse rollback paths\n' "$run_pkg" >> "$out"
fi
if [ ! -x "$apply_rb" ]; then
  printf 'FAIL %s:1 apply_rollback.sh must exist and be executable\n' "$apply_rb" >> "$out"
else
  if grep -Eq -- '--single-transaction|(^|[[:space:]])-1([[:space:]]|$)' "$apply_rb"; then
    printf 'FAIL %s:1 apply_rollback.sh must not use an outer transaction flag\n' "$apply_rb" >> "$out"
  fi
  grep -Fq 'psql "$DB_URL" -v ON_ERROR_STOP=1 -f "$FILE"' "$apply_rb" \
    || printf 'FAIL %s:1 apply_rollback.sh must execute the checked file with ON_ERROR_STOP\n' "$apply_rb" >> "$out"
  grep -Fq 'python3 "$PARSER" --wrapped "$FILE"' "$apply_rb" \
    || printf 'FAIL %s:1 apply_rollback.sh must reject files without a top-level wrapper before psql\n' "$apply_rb" >> "$out"
  probe_unwrapped=supabase/rollbacks/20261228160000_h04_rollback.sql
  if [ -f "$probe_unwrapped" ]; then
    probe_out=$(env -u DB_URL "$apply_rb" "$probe_unwrapped" 2>&1); probe_rc=$?
    if [ "$probe_rc" -ne 2 ] || ! printf '%s' "$probe_out" | grep -Fq 'REFUSED: rollback file must have one leading BEGIN;'; then
      printf 'FAIL %s:1 apply_rollback.sh did not refuse an existing unwrapped rollback before execution\n' "$apply_rb" >> "$out"
    fi
  fi
  probe_outside=$migration_doc
  if [ -f "$probe_outside" ]; then
    probe_out=$(env -u DB_URL "$apply_rb" "$probe_outside" 2>&1); probe_rc=$?
    if [ "$probe_rc" -ne 2 ] || ! printf '%s' "$probe_out" | grep -Fq 'REFUSED: file must be under supabase/rollbacks'; then
      printf 'FAIL %s:1 apply_rollback.sh did not refuse a path outside supabase/rollbacks\n' "$apply_rb" >> "$out"
    fi
  fi
fi
if [ ! -x "$boundary_parser" ] && [ ! -f "$boundary_parser" ]; then
  printf 'FAIL %s:1 missing rollback transaction-boundary parser\n' "$boundary_parser" >> "$out"
fi
if [ ! -f "$rollback_baseline" ]; then
  printf 'FAIL %s:1 missing fixed legacy rollback fingerprint baseline\n' "$rollback_baseline" >> "$out"
elif [ "$(sha256sum "$rollback_baseline" | cut -d' ' -f1)" != "$expected_baseline_sha256" ]; then
  printf 'FAIL %s:1 legacy rollback baseline changed; additions or edits require reviewed code changes\n' "$rollback_baseline" >> "$out"
fi

declare -A rollback_legacy=()
declare -A rollback_seen=()
if [ -f "$rollback_baseline" ] && [ "$(sha256sum "$rollback_baseline" | cut -d' ' -f1)" = "$expected_baseline_sha256" ]; then
  while read -r h p; do
    [ -n "${h:-}" ] && [ "${h#\#}" = "$h" ] || continue
    if [[ ! "$h" =~ ^[0-9a-f]{64}$ ]] || [[ "$p" != supabase/rollbacks/*.sql ]] || [ -n "${rollback_legacy[$p]+x}" ]; then
      printf 'FAIL %s:1 malformed or duplicate legacy rollback baseline entry\n' "$rollback_baseline" >> "$out"
      continue
    fi
    rollback_legacy["$p"]="$h"
  done < "$rollback_baseline"
fi
shopt -s nullglob
rollback_files=(supabase/rollbacks/*.sql)
wrapped_count=0
legacy_count=0
for f in "${rollback_files[@]}"; do
  if [ ! -f "$boundary_parser" ]; then continue; fi
  if python3 "$boundary_parser" --wrapped "$f" >/dev/null 2>&1; then
    wrapped_count=$((wrapped_count + 1))
    if [ -n "${rollback_legacy[$f]:-}" ]; then
      printf 'FAIL %s:1 now has a wrapper but remains in the fixed legacy baseline\n' "$f" >> "$out"
    fi
  else
    h=$(sha256sum "$f" | cut -d' ' -f1)
    if [ "${rollback_legacy[$f]:-}" = "$h" ]; then
      legacy_count=$((legacy_count + 1))
      rollback_seen["$f"]=1
      printf 'WARN %s:1 legacy rollback lacks BEGIN/COMMIT; unchanged fingerprint; no supported route until wrapped\n' "$f" >> "$out"
    else
      printf 'FAIL %s:1 rollback file must have exactly one leading BEGIN and one final COMMIT/ROLLBACK, without other top-level transaction controls (not in unchanged legacy baseline)\n' "$f" >> "$out"
    fi
  fi
done
for f in "${!rollback_legacy[@]}"; do
  [ -n "${rollback_seen[$f]:-}" ] || printf 'FAIL %s:1 legacy baseline path is missing or no longer matches its fingerprint\n' "$f" >> "$out"
done

issues=$(grep -c '^FAIL' "$out" || true)
cat "$out"
printf 'SUMMARY files=%d rollback_files=%d wrapped=%d legacy_unwrapped=%d issues=%d\n' \
  "${#files[@]}" "${#rollback_files[@]}" "$wrapped_count" "$legacy_count" "${issues:-0}"
if [ "${issues:-0}" -eq 0 ]; then printf 'OK\n'; exit 0; else exit 1; fi
