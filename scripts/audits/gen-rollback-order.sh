#!/usr/bin/env bash
# يولّد قسم «ترتيب الرجوع» في docs/reports/MANIFEST.md من package-migrations.txt.
# السبب: ملفات رجوع كتير بيعرّفوا نفس الدالة، وآخر ملف بيشتغل هو اللي بيفوز.
# فالترتيب مش تفصيلة — هو اللي بيحدد جسم الدالة اللي هيفضل بعد الرجوع.
#
# الاستخدام: scripts/audits/gen-rollback-order.sh [--check]
set -euo pipefail
cd "$(dirname "$0")/../.."

LIST=scripts/audits/package-migrations.txt
RBDIR=supabase/rollbacks
OUT=$(mktemp)
MAN=docs/reports/MANIFEST.md
# `set --` جوه حلقة الدوال بيدوس على $1 — فنمسك الوضع بدري
MODE=${1:-}

mapfile -t MIGS < <(grep -vE '^\s*(#|$)' "$LIST")
# ملف الرجوع المشترك بيتكرر في القائمة (ترحيلان → نفس ملف الرجوع).
# بيتحسب مرة واحدة، عند **آخر** ترحيل بيستخدمه — لأن الرجوع بيتم بعد التطبيق كله.
declare -A LASTIDX
i=0
while IFS= read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  if [ "$m" = "$line" ]; then rb="${m%.sql}.rollback.sql"; else rb=${line##* -> }; fi
  LASTIDX["$rb"]=$i
  i=$((i+1))
done < "$LIST"
mapfile -t RBS < <(for rb in "${!LASTIDX[@]}"; do echo "${LASTIDX[$rb]} $rb"; done                    | sort -n | awk '{ $1=""; sub(/^ /,""); print }')

# دالة → أرقام ملفات الرجوع اللي بتعرّفها (بترتيب التطبيق)
declare -A FNS
for i in "${!RBS[@]}"; do
  f="$RBDIR/${RBS[$i]}"
  [ -f "$f" ] || continue
  while read -r fn; do
    [ -n "$fn" ] && FNS["$fn"]+="$((i+1)) "
  done < <(grep -oiE 'create or replace function +(public\.)?[a-z0-9_]+' "$f" \
           | sed -E 's/.*function +//I; s/^public\.//I' | sort -u)
done

{
  echo '<!-- BEGIN GENERATED ROLLBACK ORDER -->'
  echo
  echo '### ترتيب الرجوع'
  echo
  echo 'الرجوع بيتنفّذ **بترتيب معاكس للتطبيق**، ملف واحد في المرة، وبنفس الجلسة:'
  echo
  echo '```'
  n=${#RBS[@]}
  for i in $(seq $((n-1)) -1 0); do
    printf '%2d. supabase/rollbacks/%s\n' "$n" "${RBS[$i]}"
    n=$((n-1))
  done
  echo '```'
  echo
  echo '**دوال معرَّفة في أكتر من ملف رجوع في الحزمة — آخر ملف بيشتغل هو اللي بيفوز:**'
  echo
  echo '| الدالة | ملفات الرجوع اللي بتعرّفها (بترتيب التطبيق) | لازم تتراجع الأول |'
  echo '|---|---|---|'
  any=0
  for fn in $(printf '%s\n' "${!FNS[@]}" | sort); do
    set -- ${FNS[$fn]}
    [ $# -lt 2 ] && continue
    any=1
    cells=""
    for i in "$@"; do cells+="\`${RBS[$((i-1))]%.rollback.sql}\` · "; done
    cells=${cells% · }
    last=""
    for i in "$@"; do last="$i"; done
    printf '| `%s` | %s | **%d** — `%s` |\n' "$fn" "$cells" "$last" "${RBS[$((last-1))]%.rollback.sql}"
  done
  [ "$any" -eq 0 ] && echo '| — | مفيش | — |'
  echo
  echo '<!-- END GENERATED ROLLBACK ORDER -->'
} > "$OUT"

if [ "$MODE" = "--check" ]; then
  CUR=$(mktemp)
  sed -n '/<!-- BEGIN GENERATED ROLLBACK ORDER -->/,/<!-- END GENERATED ROLLBACK ORDER -->/p' "$MAN" > "$CUR"
  if diff -q "$CUR" "$OUT" >/dev/null 2>&1; then
    echo "rollback-order: OK — قسم الترتيب مطابق للشجرة"
    exit 0
  fi
  echo "rollback-order: MISMATCH — القسم مش مطابق. شغّل السكربت بدون --check:"
  diff -u "$CUR" "$OUT" | head -30
  exit 1
fi

if [ "$MODE" != "--check" ]; then
python3 - "$MAN" "$OUT" <<'PY'
import sys,re
man,block=sys.argv[1],sys.argv[2]
s=open(man,encoding='utf-8').read()
b=open(block,encoding='utf-8').read()
pat=re.compile(r'<!-- BEGIN GENERATED ROLLBACK ORDER -->.*?<!-- END GENERATED ROLLBACK ORDER -->\n?',re.S)
if pat.search(s): s=pat.sub(b,s)
else: s=s.rstrip()+'\n\n'+b
open(man,'w',encoding='utf-8').write(s)
print("MANIFEST.md: قسم ترتيب الرجوع اتولّد")
PY
fi
