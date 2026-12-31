#!/usr/bin/env bash
# رجوع الحزمة **بالسلسلة الكاملة**، بالترتيب المعاكس المولّد في المانيفست.
# الاختبار التاني (test_dn_stock_rollback.sh) بيرجّع ملف واحد بس — ده بيرجّع الـ16.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة اختبار}
SRC=${2:-postgres}
[ -f scripts/audits/package-migrations.txt ] || { echo "مش في جذر المستودع"; exit 1; }
PSQL="psql -h /tmp -p 5434 -U postgres -X -q -v ON_ERROR_STOP=1"

fp() { $PSQL -d "$1" -tAc "
  select md5(string_agg(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')='||md5(p.prosrc),
                        '|' order by p.proname, pg_get_function_identity_arguments(p.oid)))
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public'"; }

ok=0; bad=0
chk(){ if [ "$2" = "$3" ]; then echo "  ✔ $1"; ok=$((ok+1)); else echo "  ✘ $1"; echo "     متوقع $3"; echo "     طلع   $2"; bad=$((bad+1)); fi; }

$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h /tmp -p 5434 -U postgres -T "$SRC" "$DB" || { echo "تعذّر إنشاء $DB"; exit 1; }

BASE=$(fp "$DB")
echo "بصمة الاسترجاع النضيف: $BASE"

echo; echo "— تطبيق الحزمة (20 ترحيل) —"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  $PSQL -d "$DB" -f "supabase/migrations/$m" >/dev/null 2>&1 || { echo "  ✘ فشل تطبيق $m"; exit 1; }
  n=$((n+1))
done < scripts/audits/package-migrations.txt
echo "  ✔ $n ترحيل اتطبّقوا"
[ "$n" -ge 20 ] || { echo "  ✘ عدد الترحيلات $n — متوقع 20"; exit 1; }
AFTER=$(fp "$DB")
[ "$BASE" = "$AFTER" ] && echo "  ⚠ الحزمة ماغيّرتش أي دالة؟ راجع" || echo "  بصمة بعد التطبيق: $AFTER"

echo; echo "— الرجوع بالسلسلة الكاملة (معاكس للتطبيق) —"
# الترتيب المعاكس من المانيفست المولّد نفسه
mapfile -t ORDER < <(sed -n '/BEGIN GENERATED ROLLBACK ORDER/,/END GENERATED ROLLBACK ORDER/p' docs/reports/MANIFEST.md \
  | grep -oE '^[0-9 ]+\. supabase/rollbacks/[^ ]+\.sql' | sed -E 's/^[0-9 ]+\. //')
echo "  عدد ملفات الرجوع في السلسلة: ${#ORDER[@]}"
[ "${#ORDER[@]}" -ge 16 ] || { echo "  ✘ السلسلة فاضية أو ناقصة"; exit 1; }
i=0
for f in "${ORDER[@]}"; do
  i=$((i+1))
  if $PSQL -d "$DB" -f "$f" >/tmp/rb_$i.log 2>&1; then
    echo "  ✔ $i ${f##*/}"
  else
    echo "  ✘ $i ${f##*/}"; sed -n '1,6p' /tmp/rb_$i.log | sed 's/^/       /'
    bad=$((bad+1)); break
  fi
done

END=$(fp "$DB")
echo
chk "بصمة الدوال بعد الرجوع = الاسترجاع النضيف" "$END" "$BASE"
echo
if [ "$bad" -eq 0 ]; then echo "النتيجة: ✔ — سلسلة الرجوع كاملة رجّعت الدوال لحالتها"; else echo "النتيجة: ✘ — $bad إخفاق"; fi
dropdb -h /tmp -p 5434 -U postgres "$DB" 2>/dev/null
exit $([ "$bad" -eq 0 ] && echo 0 || echo 1)
