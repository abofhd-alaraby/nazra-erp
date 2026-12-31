#!/usr/bin/env bash
# مقارنة بصمة مخطط بأساس محفوظ — تفشل تلقائيًا عند أي فرق.
# الاستخدام: DB="postgres://..." scripts/w2-schema-compare.sh [baseline]
set -euo pipefail
DB="${DB:?set DB}"
here="$(cd "$(dirname "$0")" && pwd)"
baseline="${1:-$here/w2-fingerprint-baseline.txt}"
tmp="$(mktemp)"
psql "$DB" -X -At -v ON_ERROR_STOP=1 -f "$here/w2-schema-fingerprint.sql" | sort > "$tmp"
if diff -u "$baseline" "$tmp" > /tmp/w2-fp.diff; then
  echo "بصمة المخطط مطابقة للأساس ($(wc -l < "$tmp") سطر)"
  rm -f "$tmp"; exit 0
fi
echo "فرق في بصمة المخطط — التفاصيل في /tmp/w2-fp.diff:"
head -40 /tmp/w2-fp.diff
echo "المجموع: حُذف $(grep -c '^-' /tmp/w2-fp.diff || true) · أُضيف $(grep -c '^+' /tmp/w2-fp.diff || true) سطر"
rm -f "$tmp"; exit 1
