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
#   5. a .sql file that ships DDL (CREATE/DROP/ALTER) opens with BEGIN; and closes with
#      COMMIT; (or ROLLBACK; for a read). Files listed with their current sha256 in
#      sql-wrap-baseline.txt are grandfathered: editing one re-arms the check for it.
#
# exit: 0 clean · 1 issues found · 2 nothing to check
set -uo pipefail
out=$(mktemp) || exit 2
trap 'rm -f "$out"' EXIT

files=("$@")
if [ ${#files[@]} -eq 0 ]; then
  mapfile -t files < <(ls -1 supabase/migrations/*.sql supabase/repairs/*.sql supabase/pending/*.sql \
    docs/DEPLOYMENT_GUIDE.md docs/deployment/*.md 2>/dev/null | sort)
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
  [ -f "$f" ] || continue
  for entry in "${patterns[@]}"; do
    name="${entry%%|*}"; rx="${entry#*|}"
    grep -n -E "$rx" "$f" 2>/dev/null | cut -d: -f1 | while read -r n; do
      printf 'FAIL %s:%s secret/identity category=%s (value not printed)\n' "$f" "$n" "$name"
    done >> "$out"
  done
done

# 4) migration filenames
mig=$(ls -1 supabase/migrations/*.sql 2>/dev/null || true)
if [ -n "$mig" ]; then
  printf '%s\n' "$mig" | xargs -n1 basename | sed 's/_.*//' | sort | uniq -d | while read -r d; do
    printf 'FAIL migration prefix duplicated: %s\n' "$d"
  done >> "$out"
  printf '%s\n' "$mig" | xargs -n1 basename | grep -v -E '^[0-9]{14}_' | while read -r b; do
    printf 'FAIL migration filename without a 14-digit prefix: %s\n' "$b"
  done >> "$out"
fi

# 5) transaction wrapper around shipped DDL
basefile="$(dirname "$0")/sql-wrap-baseline.txt"
declare -A waived=()
if [ -f "$basefile" ]; then
  while read -r h p; do [ -n "${h:-}" ] && [ -n "${p:-}" ] && waived["$p"]="$h"; done < "$basefile"
fi
for f in "${files[@]}"; do
  is_sql "$f" || continue; [ -f "$f" ] || continue
  grep -qE '^[[:space:]]*(CREATE|DROP|ALTER)[[:space:]]' "$f" || continue
  h=$(sha256sum "$f" | cut -d' ' -f1)
  [ "${waived[$f]:-}" = "$h" ] && continue
  first=$(grep -vE '^[[:space:]]*(--|$)' "$f" | head -1 | tr -d '[:space:]')
  last=$(grep -vE '^[[:space:]]*(--|$)' "$f" | tail -1 | tr -d '[:space:]')
  [ "$first" = "BEGIN;" ] || printf 'FAIL %s:1 ships DDL but does not open with BEGIN;\n' "$f" >> "$out"
  case "$last" in
    'COMMIT;'|'ROLLBACK;') ;;
    *) printf 'FAIL %s:%s ships DDL but does not close with COMMIT; (or ROLLBACK;)\n' "$f" "$(wc -l < "$f")" >> "$out" ;;
  esac
done

issues=$(grep -c '^FAIL' "$out" || true)
cat "$out"
printf 'SUMMARY files=%d issues=%d\n' "${#files[@]}" "${issues:-0}"
if [ "${issues:-0}" -eq 0 ]; then printf 'OK\n'; exit 0; else exit 1; fi
