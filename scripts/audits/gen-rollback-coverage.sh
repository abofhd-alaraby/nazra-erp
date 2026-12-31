#!/usr/bin/env bash
# يولّد جدول تغطية الرجوع في docs/reports/MANIFEST.md من scripts/audits/package-migrations.txt.
# الجدول مايتكتبش بالإيد: الأسماء والترتيب من ملف القائمة، ووجود ملف الرجوع
# بيتأكد من supabase/rollbacks/ نفسها.
#
# الاستخدام:  scripts/audits/gen-rollback-coverage.sh [--check]
#   --check  بيقارن الموجود بالمتولّد ويخرج 1 لو فيه فرق أو ترحيل بلا رجوع.
set -euo pipefail
cd "$(dirname "$0")/../.."

LIST=scripts/audits/package-migrations.txt
RBDIR=supabase/rollbacks
OUT=$(mktemp)
MISSING=0
N=0
FILES=()

{
  echo '<!-- BEGIN GENERATED ROLLBACK COVERAGE -->'
  echo '| # | الميجريشن | ملف الرجوع |'
  echo '|---|---|---|'
  while IFS= read -r line; do
    case "$line" in \#*|"") continue;; esac
    m=${line%% -> *}
    if [ "$m" = "$line" ]; then
      rb="${m%.sql}.rollback.sql"
      cell="\`…${rb#*_}\`"
    else
      rb=${line##* -> }
      cell="← \`…${rb#*_}\` (رجوع مشترك)"
    fi
    N=$((N+1))
    if [ ! -f "$RBDIR/$rb" ]; then
      echo "  ✘ $m → $rb مفقود" >&2
      MISSING=$((MISSING+1))
      cell="**مفقود**"
    fi
    FILES+=("$rb")
    printf '| %d | `%s` | %s |\n' "$N" "${m%.sql}" "$cell"
  done < "$LIST"
  UNIQ=$(printf '%s\n' "${FILES[@]}" | sort -u | wc -l)
  echo ''
  echo "**$(grep -vcE '^\s*(#|\$)' "$LIST") ميجريشن · $UNIQ ملف رجوع · الفرق $((N-UNIQ))، كلهم مذكورين فوق بتغطيتهم.**"
  echo '<!-- END GENERATED ROLLBACK COVERAGE -->'
} > "$OUT"

if [ "$MISSING" -gt 0 ]; then
  echo "rollback-pairs: FAIL — $MISSING ترحيل بلا ملف رجوع" >&2
  exit 1
fi

MAN=docs/reports/MANIFEST.md
if [ "${1:-}" = "--check" ]; then
  CUR=$(mktemp)
  sed -n '/<!-- BEGIN GENERATED ROLLBACK COVERAGE -->/,/<!-- END GENERATED ROLLBACK COVERAGE -->/p' "$MAN" > "$CUR"
  if diff -q "$CUR" "$OUT" >/dev/null; then
    echo "rollback-pairs: OK — كل ترحيل في الحزمة ليه ملف رجوع، والجدول مطابق للشجرة"
    exit 0
  fi
  echo "rollback-pairs: MISMATCH — جدول التغطية مش مطابق:"
  diff "$CUR" "$OUT" | head -30
  exit 1
fi

python3 - "$MAN" "$OUT" <<'PY'
import sys,re
man,gen=sys.argv[1],sys.argv[2]
s=open(man,encoding='utf-8').read()
block=open(gen,encoding='utf-8').read().rstrip()+"\n"
pat=re.compile(r'<!-- BEGIN GENERATED ROLLBACK COVERAGE -->.*?<!-- END GENERATED ROLLBACK COVERAGE -->\n?', re.S)
if pat.search(s):
    s=pat.sub(block, s)
else:
    raise SystemExit("rollback-pairs: علامات الكتلة المولّدة مش موجودة في المانيفست")
open(man,'w',encoding='utf-8').write(s)
print("rollback-pairs: regenerated")
PY
