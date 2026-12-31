#!/usr/bin/env bash
# سجل بناء من الصفر — أساس Supabase مصغّر + تاريخ الترحيلات كامل، ثم الحزمة.
# الاستخدام: acl_fresh_build.sh <اسم قاعدة جديدة>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}
BASE_SQL=${2:-/tmp/fresh/base.sql}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1"

echo "# سجل بناء من الصفر — كام دالة بتفضل مفتوحة على تثبيت جديد"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $($PSQL -d postgres -tAc 'select version()')"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_fresh_build.sh $DB $BASE_SQL"
echo
echo "## الأساس المصغّر (مش Supabase كامل — بديل موصوف)"
echo "\$ psql -d $DB -f $BASE_SQL"
$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$DB"
$PSQL -d "$DB" -f "$BASE_SQL" 2>&1 | grep -iE "error" | head -3
echo "المخططات: $(psql -h $PGHOST -p $PGPORT -U $PGUSER -d $DB -X -tAc "select string_agg(nspname,',' order by nspname) from pg_namespace where nspname in ('auth','storage','extensions','public')")"
echo "الامتدادات: $(psql -h $PGHOST -p $PGPORT -U $PGUSER -d $DB -X -tAc "select string_agg(extname||'@'||n.nspname,', ' order by extname) from pg_extension e join pg_namespace n on n.oid=e.extnamespace")"
echo
echo "## تاريخ الترحيلات كامل، ثم الحزمة"
ok=0; fail=0; skip=0; : > /tmp/fresh/fail_$$.txt
for f in $(ls supabase/migrations/*.sql | sort); do
  b=$(basename "$f")
  if grep -q "CREATE EXTENSION IF NOT EXISTS pg_cron" "$f"; then
    skip=$((skip+1)); echo "  تخطّي (pg_cron مش متاح محليًا): $b"; continue
  fi
  if err=$(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" 2>&1); then ok=$((ok+1))
  else fail=$((fail+1)); echo "  فشل: $b :: $(echo "$err" | grep -m1 ERROR | cut -c1-150)"; fi
done
echo "نجح: $ok · فشل: $fail · تخطّى: $skip"
echo
echo "## الحالة بعد البناء"
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$DB" -X -tAF' | ' -c "
select count(*) as دوال_public,
       count(*) filter (where p.proacl is null) as proacl_null,
       count(*) filter (where p.proacl is null
                          or exists(select 1 from aclexplode(p.proacl) e left join pg_roles ro on ro.oid=e.grantee
                                    where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon'))) as مفتوحة,
       count(*) filter (where has_function_privilege('authenticated', p.oid,'EXECUTE')) as authenticated,
       count(*) filter (where has_function_privilege('anon', p.oid,'EXECUTE')) as anon
from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'"
echo
echo "## المفتوحة بالاسم"
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$DB" -X -tA -c "
select p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and (p.proacl is null
  or exists(select 1 from aclexplode(p.proacl) e left join pg_roles ro on ro.oid=e.grantee
            where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon')))
order by 1"
rm -f /tmp/fresh/fail_$$.txt
