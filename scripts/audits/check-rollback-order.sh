#!/usr/bin/env bash
# يتحقق إن ملفات الرجوع بتتراجع بترتيب معاكس للتطبيق، ويطلّع الدوال اللي
# أكتر من ملف رجوع بيعرّفها — دي اللي الترتيب فيها بيغيّر النتيجة.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

PKG=scripts/audits/package-migrations.txt
ROLL=supabase/rollbacks
fail=0

# ١) كل ترحيل في الحزمة ليه ملف رجوع
while read -r m; do
  [ -z "$m" ] && continue
  base="${m%.sql}"
  if ! ls "$ROLL"/"$base"* >/dev/null 2>&1; then
    echo "ناقص: رجوع للترحيل $m"; fail=1
  fi
done < "$PKG"

# ٢) الدوال المعرَّفة في أكتر من ملف رجوع داخل الحزمة
declare -A owners
for m in $(cat "$PKG"); do
  base="${m%.sql}"
  f=$(ls "$ROLL"/"$base"* 2>/dev/null | head -1)
  [ -z "$f" ] && continue
  for fn in $(grep -oiE 'create or replace function +(public\.)?[a-z0-9_]+' "$f" \
              | sed -E 's/.*function +//I; s/^public\.//I' | sort -u); do
    owners["$fn"]+="$m "
  done
done

echo "ترتيب الرجوع المطلوب (معاكس للتطبيق):"
i=$(wc -l < "$PKG")
for m in $(tac "$PKG"); do
  printf '  %2d. %s\n' "$i" "${m%.sql}"; i=$((i-1))
done
echo

echo "دوال معرَّفة في أكتر من ملف رجوع — آخر ملف بيشتغل هو اللي بيفوز:"
dup=0
for fn in "${!owners[@]}"; do
  n=$(echo ${owners[$fn]} | wc -w)
  if [ "$n" -gt 1 ]; then
    dup=1
    echo "  $fn"
    echo "    معرَّفة في: ${owners[$fn]}"
    first=""
    for m in $(tac "$PKG"); do
      case " ${owners[$fn]} " in *" $m "*) [ -z "$first" ] && first="$m";; esac
    done
    echo "    لازم تتراجع الأول: ${first%.sql}  (وبعدها الباقي بترتيب معاكس)"
  fi
done
[ "$dup" -eq 0 ] && echo "  (مفيش)"

[ "$fail" -eq 0 ] && echo && echo "rollback-order: OK — كل ترحيل ليه رجوع، والترتيب موثّق فوق"
exit "$fail"
