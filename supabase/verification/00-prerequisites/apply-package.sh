#!/bin/bash
# يطبّق حزمة المستندات والتكلفة بالترتيب على قاعدة موجودة، ويتوقف عند أول فشل.
# القائمة والترتيب من scripts/audits/package-migrations.txt — مش مكتوبين هنا.
# التشغيل: ./apply-package.sh <قاعدة>
set -u
DB=${1:?اسم القاعدة مطلوب}
cd "$(dirname "$0")/../../.."
LIST=scripts/audits/package-migrations.txt
P="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -v ON_ERROR_STOP=1"
N=0
while IFS= read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  N=$((N+1))
  if OUT=$($P -f "supabase/migrations/$m" 2>&1); then
    echo "  ✔ $N · $m"
  else
    echo "  ✘ $N · $m"
    echo "$OUT" | head -8
    echo "توقف عند $m — الحزمة ما اكتملتش"
    exit 1
  fi
done < "$LIST"
echo "الحزمة اكتملت: $N ترحيل على $DB"
