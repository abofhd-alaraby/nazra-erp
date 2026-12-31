#!/usr/bin/env bash
# مرجع إصدار سابق محفوظ في المستودع — قايمة ملفات + بصمات، من رأس محدد.
# الاستخدام: scripts/audits/gen-release-baseline.sh <ref> <output.md>
set -euo pipefail
cd "$(dirname "$0")/../.." || exit 1
REF=${1:?رأس مطلوب}
OUT=${2:?ملف الخروج مطلوب}

commit=$(git rev-parse "$REF")
tree=$(git rev-parse "$REF^{tree}")
date=$(git log -1 --format=%aI "$REF")

{
  echo "# مرجع إصدار سابق — \`${commit:0:8}\`"
  echo
  echo "مرجع **ثابت ومحفوظ في المستودع**، مستقل عن أي رقعة لاحقة."
  echo "الغرض: يبقى فيه خط أساس تقارن بيه الإصدارات القادمة، مش ذاكرة ولا رسالة."
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| الرأس | \`$commit\` |"
  echo "| الشجرة | \`$tree\` |"
  echo "| التاريخ | $date |"
  echo "| الترحيلات | $(git ls-tree -r --name-only "$REF" supabase/migrations/ | grep -c '\.sql$') |"
  echo
  echo "## بصمات الترحيلات"
  echo
  echo "| الملف | sha256 |"
  echo "|---|---|"
  while read -r f; do
    h=$(git show "$REF:$f" | sha256sum | cut -d' ' -f1)
    echo "| \`${f#supabase/migrations/}\` | \`$h\` |"
  done < <(git ls-tree -r --name-only "$REF" supabase/migrations/ | grep '\.sql$' | sort)
} > "$OUT"

echo "اتولّد: $OUT ($(grep -c '^| `' "$OUT") بصمة)"
