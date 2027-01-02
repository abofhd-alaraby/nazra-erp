#!/bin/bash
export PATH=/tmp/pg16srv/usr/lib/postgresql/16/bin:$PATH
REPO=/tmp/nazra-repo
DONE=/tmp/build_done.txt
LOG=/tmp/build_results.txt
touch "$DONE" "$LOG"
cd "$REPO"
git fetch origin main -q 2>/dev/null
git checkout -q origin/main 2>/dev/null || true
for f in $(ls supabase/migrations/*.sql | sort); do
  if grep -qxF "$f" "$DONE"; then continue; fi
  if psql -h /tmp -U postgres -d postgres -v ON_ERROR_STOP=1 -q -f "$f" >/tmp/one.log 2>&1; then
    echo "OK   $f" >> "$LOG"
  else
    echo "FAIL $f :: $(grep -m1 -i 'error' /tmp/one.log | cut -c1-200)" >> "$LOG"
  fi
  echo "$f" >> "$DONE"
done
echo "APPLIED=$(grep -c '^OK' "$LOG") FAILED=$(grep -c '^FAIL' "$LOG")"
