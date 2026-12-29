#!/usr/bin/env bash
# check-migration-commits.sh — ملف ميجريشن فيه `commit;` في النص بيسيب نص الشغل
# متعمول commit لو اللي بعده فشل، والسجل بيقول نجاح. الملف ده بيمنع التكرار.
#
#   ./check-migration-commits.sh            # يفحص supabase/migrations
#   ./check-migration-commits.sh --self-test
#
# القاعدة: `commit;` مسموح **بس** كآخر سطر فعلي في الملف (آخر سطر مش فاضي ومش تعليق).
# الاستثناءات بالاسم **والبصمة** مع بعض: ملف اتنفّذ خلاص مايتعدّلش (التعديل بيخلق
# بصمة جديدة وبيخلط التاريخ)، والبصمة بتخلي أي تعديل عليه يبان بدل ما يعدّي بالسكوت.
set -uo pipefail

EXEMPT=(
  # ملف واحد اتنفّذ فعلًا على المنشورة وفيه commit; في النص (سطر ٣٧ من ١٠٩، وبعده
  # دوال بتتعمل create or replace). مش هيتعدّل: التعديل بيخلق بصمة جديدة وبيخلط
  # التاريخ. البصمة في الاستثناء عشان أي تعديل عليه يبان بدل ما يعدّي بالسكوت.
  # (20261209170000_accounting_posting_atomic.sql مش استثناء: الـCOMMIT بتاعه آخر
  #  سطر فعلي — اللي بعده تعليقات بس — فمش حالة مخالفة أصلًا.)
  "supabase/migrations/20261204093000_role_permissions_page_truth.sql f54195555f78299c969b29de4ca4583e7272711fd962fc636ae0d7123cd8d681"
)

is_exempt() {
  local f="$1" sha="$2" e
  for e in "${EXEMPT[@]}"; do
    [ "$e" = "$f $sha" ] && return 0
  done
  return 1
}

check_dir() {
  local dir="$1" f last ln sha bad=0 n=0
  for f in "$dir"/*.sql; do
    [ -f "$f" ] || continue
    n=$((n+1))
    last=$(awk '{ if ($0 !~ /^[[:space:]]*$/ && $0 !~ /^[[:space:]]*--/) last=NR } END { print last+0 }' "$f")
    sha=$(sha256sum "$f" | cut -d' ' -f1)
    while read -r ln; do
      [ -z "$ln" ] && continue
      [ "$ln" = "$last" ] && continue
      if is_exempt "$f" "$sha"; then
        echo "EXEMPT $f:$ln (commit; قبل آخر سطر $last — استثناء موثّق بالبصمة)"
        continue
      fi
      echo "FAIL $f:$ln commit; مش آخر سطر فعلي (آخر سطر: $last)"
      bad=$((bad+1))
    done < <(awk 'tolower($0) ~ /^[[:space:]]*commit[[:space:]]*;[[:space:]]*$/ { print NR }' "$f")
  done
  echo "checked=$n violations=$bad"
  [ "$bad" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
  tmp=$(mktemp -d); fail=0
  mkdir -p "$tmp/ok" "$tmp/bad"
  printf 'create table x(id int);\ncommit;\n' > "$tmp/ok/a.sql"
  printf 'create table x(id int);\ncommit;\nselect 1;\n' > "$tmp/bad/b.sql"
  printf 'create table x(id int);\ncommit;  -- done\n' > "$tmp/ok/c.sql"
  check_dir "$tmp/ok"  >/dev/null || { echo "SELFTEST FAIL: a trailing commit was rejected"; fail=1; }
  check_dir "$tmp/bad" >/dev/null && { echo "SELFTEST FAIL: a mid-file commit passed"; fail=1; }
  rm -rf "$tmp"
  [ "$fail" -eq 0 ] && { echo "SELFTEST OK: 3/3"; exit 0; }
  echo "SELFTEST FAILED"; exit 1
fi

check_dir "${1:-supabase/migrations}"
