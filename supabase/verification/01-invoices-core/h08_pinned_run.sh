#!/usr/bin/env bash
# قياس H08b وH08c على **مرجع مثبّت** — والبصمات مكتوبة، مش الأسماء.
# المرجع المثبّت: رأس + شجرة + بصمة قايمة الحزمة + بصمة كل ترحيل + هوية القالب.
# الاستخدام: h08_pinned_run.sh <قالب> <بادئة قواعد>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
TPL=${1:?اسم قاعدة القالب}
PREFIX=${2:?بادئة أسماء قواعد القياس}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"

echo "# سجل قياس H08b وH08c على مرجع مثبّت"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -X -tAc 'select version()')"
echo "# الأمر  : supabase/verification/01-invoices-core/h08_pinned_run.sh $TPL $PREFIX"
echo
echo "## المرجع المثبّت"
echo "قايمة الحزمة: scripts/audits/package-migrations.txt"
echo "  sha256 = $(sha256sum scripts/audits/package-migrations.txt | cut -d' ' -f1)"
echo "  عدد الترحيلات = $(grep -cvE '^\s*(#|$)' scripts/audits/package-migrations.txt)"
echo "بصمات الترحيلات في الحزمة:"
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  printf '  %s  %s\n' "$(sha256sum "supabase/migrations/$m" | cut -d' ' -f1)" "$m"
done < scripts/audits/package-migrations.txt
echo "ترحيلات H08b/H08c:"
for m in 20261228203000_h08b_void_invoice_lock.sql 20261228203001_h08b_void_invoice_idempotent.sql; do
  printf '  %s  %s\n' "$(sha256sum "supabase/migrations/$m" 2>/dev/null | cut -d' ' -f1)" "$m"
done
echo "سكربتات القياس:"
for f in void_race3.sh deadlock_8x4.sh writers_enumerated.sql writers.md; do
  printf '  %s  supabase/verification/01-invoices-core/%s\n' "$(sha256sum "supabase/verification/01-invoices-core/$f" | cut -d' ' -f1)" "$f"
done
echo "القالب: $TPL — دوال public = $(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TPL" -X -tAc "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'") · جداول = $(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TPL" -X -tAc "select count(*) from pg_tables where schemaname='public'")"
echo

build() {
  local db=$1
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -X -q -c "drop database if exists \"$db\"" >/dev/null 2>&1
  createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$db"
  while read -r line; do
    case "$line" in \#*|"") continue;; esac
    m=${line%% -> *}
    psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -X -q -v ON_ERROR_STOP=1 -d "$db" -f "supabase/migrations/$m" >/dev/null 2>&1 || { echo "فشل ترحيل: $m"; return 1; }
  done < scripts/audits/package-migrations.txt
}

echo "## H08b — void_invoice"
echo "\$ createdb -T $TPL ${PREFIX}_h08b && <٢١ ترحيل> && supabase/verification/01-invoices-core/void_race3.sh ${PREFIX}_h08b"
build "${PREFIX}_h08b" || exit 1
supabase/verification/01-invoices-core/void_race3.sh "${PREFIX}_h08b"; hb=$?
echo "كود خروج H08b: $hb"
echo

echo "## H08c — الجمود على مسار الإشعار الدائن"
echo "\$ createdb -T $TPL ${PREFIX}_h08c && <٢١ ترحيل> && supabase/verification/01-invoices-core/deadlock_8x4.sh ${PREFIX}_h08c"
build "${PREFIX}_h08c" || exit 1
supabase/verification/01-invoices-core/deadlock_8x4.sh "${PREFIX}_h08c"; hc=$?
echo "كود خروج H08c: $hc"
echo
echo "## الحكم"
echo "H08b: $([ "$hb" -eq 0 ] && echo '✔ كل الفحوص نجحت' || echo "✘ فشل ($hb)")"
echo "H08c: $([ "$hc" -eq 0 ] && echo '✔ كل الفحوص نجحت' || echo "✘ فشل ($hc)")"
