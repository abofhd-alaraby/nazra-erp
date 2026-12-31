#!/usr/bin/env bash
# أثر مكان تركيب الامتداد على عدّ «الدوال المفتوحة»: pgcrypto في public مقابل extensions.
# الاستخدام: acl_extension_placement.sh <اسم قاعدة أ> <اسم قاعدة ب>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DBP=${1:?قاعدة pgcrypto في public}; DBE=${2:?قاعدة pgcrypto في extensions}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"

echo "# سجل — أثر مكان تركيب الامتداد على العدّ"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -X -tAc 'select version()')"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_extension_placement.sh $DBP $DBE"
echo
build() {
  local db=$1 base=$2
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -X -q -c "drop database if exists \"$db\"" >/dev/null 2>&1
  createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$db"
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -X -q -v ON_ERROR_STOP=1 -f "$base" >/dev/null 2>&1
  for f in $(ls supabase/migrations/*.sql | sort); do
    grep -q "CREATE EXTENSION IF NOT EXISTS pg_cron" "$f" && continue
    psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -X -q -v ON_ERROR_STOP=1 -d "$db" -f "$f" >/dev/null 2>&1
  done
}
report() {
  local db=$1 label=$2
  echo "## $label"
  echo "  الامتدادات: $(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -X -tAc "select string_agg(extname||'@'||n.nspname, ', ' order by extname) from pg_extension e join pg_namespace n on n.oid=e.extnamespace")"
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -X -tAF' | ' -c "
  select count(*) as دوال_public,
         count(*) filter (where p.proacl is null
            or exists(select 1 from aclexplode(p.proacl) e left join pg_roles ro on ro.oid=e.grantee
                      where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon'))) as مفتوحة,
         count(*) filter (where exists(select 1 from pg_depend d where d.objid=p.oid and d.deptype='e')
            and (p.proacl is null or exists(select 1 from aclexplode(p.proacl) e left join pg_roles ro on ro.oid=e.grantee
                      where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon')))) as منها_للإمتداد,
         count(*) filter (where has_function_privilege('authenticated', p.oid,'EXECUTE')) as authenticated
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'"
  echo "  (دوال_public | مفتوحة | منها للإمتداد | authenticated)"
}
build "$DBP" /tmp/fresh/base_public_ext.sql; report "$DBP" "pgcrypto في public"
echo
build "$DBE" /tmp/fresh/base.sql; report "$DBE" "pgcrypto في extensions"
