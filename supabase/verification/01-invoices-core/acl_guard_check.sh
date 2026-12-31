#!/usr/bin/env bash
# حارس القايمة البيضا — **المرجع ملف في المستودع، مش جدول في القاعدة.**
#
# المقارنة: مجموعة دوال public اللي منحها PUBLIC أو anon  ==  محتوى
# `acl_allowlist.txt` بالحرف. والحارس **ما بيكتبش** في الملف ولا بيحدّثه من
# اللي قاسه — وإلا بقى بيعتمد اللي بيشوفه.
#
# مطابقة الدور **بالاسم الكامل** (aclexplode + rolname = 'anon')، مش بالبادئة.
#
# وكمان بيتأكد إن نسخة الجدول في القاعدة (`nz_function_acl_allowlist`) مطابقة
# للملف — فمحدش يقدر يوسّع الجدول من جوه القاعدة ويعدّي.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة للفحص}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"; PH=$PGHOST; PP=$PGPORT; PU=$PGUSER
LIST="supabase/verification/01-invoices-core/acl_allowlist.txt"

[ -f "$LIST" ] || { echo "  ✘ ملف القايمة البيضا مش موجود: $LIST"; echo "النتيجة: ✘"; exit 1; }

want=$(grep -vE '^\s*(#|$)' "$LIST" | sed 's/[[:space:]]*$//' | sort)
want_n=$(printf '%s\n' "$want" | grep -c . || true)

got=$(psql -h "$PH" -p "$PP" -U "$PU" -d "$DB" -X -tA -v ON_ERROR_STOP=1 -c "
  select p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public'
    and (p.proacl is null
         or exists (select 1 from aclexplode(p.proacl) e
                    left join pg_roles ro on ro.oid = e.grantee
                    where e.privilege_type = 'EXECUTE'
                      and (e.grantee = 0 or ro.rolname = 'anon')))
  order by 1" 2>&1) || { echo "  ✘ تعذّر قراءة الكتالوج:"; echo "$got" | head -3; echo "النتيجة: ✘"; exit 1; }
got_n=$(printf '%s\n' "$got" | grep -c . || true)

if [ "$want" = "$got" ]; then
  echo "  ✔ المفتوح في القاعدة = الملف ($got_n دالة)"
else
  echo "  ✘ المفتوح ≠ الملف"
  echo "     مسموح في الملف ($want_n):"; printf '%s\n' "$want" | grep . | sed 's/^/       /'
  echo "     مفتوح في القاعدة ($got_n):"; printf '%s\n' "$got"  | grep . | sed 's/^/       /'
  echo "     جداد:"; comm -13 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/       /'
  echo "     اتقفلوا:"; comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/       /'
  echo "النتيجة: ✘"; exit 1
fi

# الجدول في القاعدة لازم يطابق الملف — عشان محدش يوسّعه من جوه القاعدة
tbl=$(psql -h "$PH" -p "$PP" -U "$PU" -d "$DB" -X -tA -c "
  select function_signature from public.nz_function_acl_allowlist order by 1" 2>/dev/null | sort)
if [ "$tbl" != "$want" ]; then
  echo "  ✘ جدول القاعدة مش مطابق للملف — حد عدّل الجدول"
  diff <(printf '%s\n' "$want") <(printf '%s\n' "$tbl") | sed 's/^/     /'
  echo "النتيجة: ✘"; exit 1
fi
echo "  ✔ جدول القاعدة مطابق للملف"
echo "النتيجة: ✔"; exit 0
