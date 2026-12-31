#!/usr/bin/env bash
# خط أساس المنح — **قابل للتحقق، مش تعليق.**
#
# الأساس: قراءة proacl على البناء المرجعي (استرجاع ٢٨ ديسمبر، قبل تطبيق الحزمة).
# المقارنة **مساواة كاملة للمصفوفة** — مش «فيه كذا» ولا تعديل أدوار مسمّاة بس.
# دالة زادت أو نقصت صلاحية واحدة = فشل.
#
# المصدر الوحيد للأساس هو الجدول تحت. أي ملف بيحتاج منح بيتولد منه، مش بيتكتب بالإيد.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1

DB=${1:?اسم قاعدة للفحص}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"; PH=$PGHOST; PP=$PGPORT; PU=$PGUSER
P="psql -h $PH -p $PP -U $PU -d $DB -X -tA -q"

# الدالة|المصفوفة المتوقعة (مرتبة)
BASELINE=(
  "get_inventory_valuation_mv|authenticated=X/postgres,postgres=X/postgres,service_role=X/postgres"
  "get_sales_summary_mv|authenticated=X/postgres,postgres=X/postgres,service_role=X/postgres"
  "refresh_customer_stats_mv|postgres=X/postgres,service_role=X/postgres"
  "refresh_enterprise_mvs|postgres=X/postgres,service_role=X/postgres"
)

bad=0; ok=0
for row in "${BASELINE[@]}"; do
  fn=${row%%|*}; want=${row##*|}
  got=$($P -c "select coalesce((select (select array_to_string(array_agg(x::text order by x::text), ',')
                                            from unnest(p.proacl) x)
                                from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                                where n.nspname='public' and p.proname='$fn' limit 1),'<مفقودة>')")
  # رتّب الطرفين قبل المقارنة — الترتيب مش جزء من المعنى
  w=$(echo "$want" | tr ',' '\n' | sort | paste -sd, -)
  g=$(echo "$got"  | tr ',' '\n' | sort | paste -sd, -)
  if [ "$w" = "$g" ]; then
    echo "  ✔ $fn"; ok=$((ok+1))
  else
    echo "  ✘ $fn"; echo "     متوقع: $w"; echo "     طلع  : $g"; bad=$((bad+1))
  fi
done

echo
if [ "$bad" -eq 0 ]; then
  echo "النتيجة: ✔ — $ok دالة مطابقة للأساس مساواة كاملة"
  exit 0
else
  echo "النتيجة: ✘ — $bad دالة خرجت عن الأساس من $((ok+bad))"
  exit 1
fi
