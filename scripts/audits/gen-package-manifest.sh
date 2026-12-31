#!/usr/bin/env bash
# يولّد كتلة البصمات في docs/reports/MANIFEST.md من الشجرة نفسها.
# المانيفست مايتكتبش بالإيد: كل بصمة بتتولد من الملف اللي على الرأس.
#
# الاستخدام:  scripts/audits/gen-package-manifest.sh [--check]
#   --check  بيقارن الموجود بالمتولّد ويخرج 1 لو فيه فرق (للبوابة في الـCI).
set -euo pipefail
cd "$(dirname "$0")/../.."

OUT=$(mktemp)
{
  echo '<!-- BEGIN GENERATED HASHES -->'
  echo '```'
  # ميجريشنات الحزمة + رجوعها، بالمسار الحقيقي في الشجرة (مش باسم الفولدر)
  for f in $(git ls-files 'supabase/migrations/*.sql' 'supabase/rollbacks/*.sql' \
                  'supabase/verification/**' 'docs/reports/*.md' | sort); do
    [ "$(basename "$f")" = "MANIFEST.md" ] && continue
    printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "$f"
  done
  echo '```'
  echo '<!-- END GENERATED HASHES -->'
} > "$OUT"

MAN=docs/reports/MANIFEST.md
if [ "${1:-}" = "--check" ]; then
  CUR=$(mktemp)
  sed -n '/<!-- BEGIN GENERATED HASHES -->/,/<!-- END GENERATED HASHES -->/p' "$MAN" > "$CUR"
  if diff -q "$CUR" "$OUT" >/dev/null; then
    echo "manifest: OK — كل البصمات مطابقة للشجرة"
    exit 0
  fi
  echo "manifest: MISMATCH — البصمات مش مطابقة للشجرة:"
  diff "$CUR" "$OUT" | head -40
  exit 1
fi

# كتابة: استبدل الكتلة القديمة (أو ضيفها لو مش موجودة)
python3 - "$MAN" "$OUT" <<'PY'
import sys,re
man,gen=sys.argv[1],sys.argv[2]
s=open(man,encoding='utf-8').read()
block=open(gen,encoding='utf-8').read().rstrip()+"\n"
pat=re.compile(r'<!-- BEGIN GENERATED HASHES -->.*?<!-- END GENERATED HASHES -->\n?', re.S)
if pat.search(s):
    s=pat.sub(block, s)
else:
    s=s.rstrip()+"\n\n## بصمات مولّدة من الشجرة\n\n"+block
open(man,'w',encoding='utf-8').write(s)
print("manifest: regenerated")
PY
