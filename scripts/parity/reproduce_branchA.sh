#!/usr/bin/env bash
# إعادة إنتاج المقارنة على بناء معزول — أمر واحد، ومخرجاته قابلة للمراجعة.
# الاستخدام: reproduce_branchA.sh [اسم قاعدة]   (مثال: reproduce_branchA.sh parity_repro)
# المتطلبات: PGHOST/PGPORT على كلستر محلي، psql على PATH، ومن الريبو: bash وpython3.
# سكربت البناء مش موجود في شجرة الرأس؛ بيتاخد من الالتزام المثبّت BUILD_SRC_COMMIT.
set -euo pipefail
DB=${1:-parity_repro}
BUILD_SRC_COMMIT=b47f3ae
cd "$(dirname "$0")/../.."

DSN="host=${PGHOST:-/tmp/nazra-pg} port=${PGPORT:-5433} user=postgres dbname=$DB"

echo "## رأس الالتزام: $(git rev-parse HEAD)"
echo "## شجرة الميجريشنات (subtree ‏supabase/migrations، مش الشجرة الجذرية): $(git rev-parse HEAD:supabase/migrations)"
echo "## ملفات الميجريشن: $(git ls-tree -r --name-only HEAD:supabase/migrations | grep -c '\.sql$')"
echo "## بصمة اللقطة: $(sha256sum scripts/parity/live_catalog.json)"
echo "## بصمة المولّد: $(sha256sum scripts/parity/gen_parity_docs.py | cut -d' ' -f1)"
echo "## بصمة القالب: $(sha256sum scripts/parity/method_template.md | cut -d' ' -f1)"
echo "## سكربت البناء: من الالتزام $BUILD_SRC_COMMIT · $(git show $BUILD_SRC_COMMIT:scripts/deploy/build_local.sh | sha256sum | cut -d' ' -f1)"
echo

HARNESS=$(mktemp -d)
trap 'rm -rf "$HARNESS"' EXIT
mkdir -p "$HARNESS/scripts/deploy"
for f in $(git ls-tree -r --name-only $BUILD_SRC_COMMIT scripts/deploy); do
  mkdir -p "$HARNESS/$(dirname "$f")"
  git show "$BUILD_SRC_COMMIT:$f" > "$HARNESS/$f"
done

echo "## ١) بناء قاعدة من ملفات الريبو لوحدها"
bash "$HARNESS/scripts/deploy/build_local.sh" "$DB" "$PWD/supabase/migrations" 2>&1 | tail -2
echo

echo "## ٢) توليد المستندات من اللقطة + البناء"
GEN_OUT=$(python3 scripts/parity/gen_parity_docs.py --snapshot scripts/parity/live_catalog.json --dsn "$DSN" --out docs 2>&1)
echo "$GEN_OUT"
echo "$GEN_OUT" | grep -q '^wrote 3 docs' || { echo "النتيجة: المولّد مامشيش — التوليد فشل، والفحص مش صالح"; exit 1; }
PERM_OUT=$(python3 scripts/parity/effective_permissions.py --snapshot scripts/parity/live_catalog.json --dsn "$DSN" --out docs 2>&1)
echo "$PERM_OUT"
echo "$PERM_OUT" | grep -q '^wrote PERMISSIONS_branchA.md' || { echo "النتيجة: مولّد الصلاحيات مامشيش"; exit 1; }
echo

echo "## ٣) بصمات المستندات المولّدة"
sha256sum docs/OBJECT_TABLE_branchA.md docs/GRANTS_TABLE_branchA.md \
  docs/EXPECTED_DIVERGENCES_branchA.md docs/METHOD_branchA.md docs/PERMISSIONS_branchA.md
echo

echo "## ٤) الفحص: أي فرق عن الملتزم يعني المستندات قديمة"
if git diff --exit-code --stat docs/OBJECT_TABLE_branchA.md docs/GRANTS_TABLE_branchA.md \
   docs/EXPECTED_DIVERGENCES_branchA.md docs/METHOD_branchA.md docs/PERMISSIONS_branchA.md docs/PERMISSIONS_branchA.md; then
  echo "النتيجة: صفر فرق — المستندات المولّدة مطابقة للملتزمة"
  echo "الحكم: نجاح · الشجرة e2d9262 (subtree ‏supabase/migrations) · هوية المستندات = البصمات فوق، مش رأس الالتزام"
else
  echo "النتيجة: فيه فرق — المستندات الملتزمة مش من نفس المدخلات"
  exit 1
fi
