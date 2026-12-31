#!/usr/bin/env bash
# سجل تشغيل لقياس المنح — يربط كل رقم بالشجرة والأمر والقاعدة.
# الاستخدام: acl_run_log.sh <اسم قاعدة جديدة> [القالب]
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}
TPL=${2:?اسم قاعدة القالب (الاسترجاع)}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1"

echo "# سجل تشغيل — قياس حالة منح الدوال (لقطة، بلا سحب ولا منح)"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $($PSQL -d postgres -tAc 'select version()')"
echo "# القالب : $TPL   ·   قاعدة القياس: $DB (جديدة)"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_run_log.sh $DB $TPL"
echo
echo "## بناء القاعدة"
$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "\$ createdb -T $TPL $DB"
echo "\$ psql -d $DB -f supabase/migrations/<كل ملف في package-migrations.txt بالترتيب>"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  $PSQL -d "$DB" -f "supabase/migrations/$m" || { echo "فشل: $m"; exit 1; }
  n=$((n+1))
done < scripts/audits/package-migrations.txt
echo "ترحيلات مطبّقة: $n (من scripts/audits/package-migrations.txt)"
echo
echo "## تعريف «مفتوحة»"
echo "دالة public مفتوحة = \`proacl IS NULL\` (الافتراضي = PUBLIC execute)"
echo "أو فيه منح EXECUTE لـPUBLIC (grantee = 0) أو للدور 'anon' بالاسم الكامل — من aclexplode، مش ببادئة نصية."
echo "المجموع ٢٧٧ = كل الدوال في المخطط public في قاعدة القياس بعد الحزمة."
echo "الترحيل 01070000 **مابيسحبش ومابيمنحش** — الأرقام هنا حالة، مش أثر تغيير."
echo
echo "## المخرج الخام"
echo "\$ psql -d $DB -c \"<استعلام المنح>\""
$PSQL -d "$DB" -tAF' | ' -c "
with f as (
  select p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as sig, p.proacl
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public')
select count(*) as total,
       count(*) filter (where proacl is null) as acl_null,
       count(*) filter (where exists(select 1 from aclexplode(proacl) e where e.privilege_type='EXECUTE' and e.grantee=0)) as public_exec,
       count(*) filter (where exists(select 1 from aclexplode(proacl) e join pg_roles ro on ro.oid=e.grantee where e.privilege_type='EXECUTE' and ro.rolname='anon')) as anon_exec,
       count(*) filter (where proacl is null
                          or exists(select 1 from aclexplode(proacl) e left join pg_roles ro on ro.oid=e.grantee
                                    where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon'))) as open_any
from f"
echo
echo "\$ psql -d $DB -c \"select has_function_privilege('public', p.oid, 'EXECUTE') ...\""
$PSQL -d "$DB" -tAF' | ' -c "
select count(*) filter (where has_function_privilege('public', p.oid, 'EXECUTE')) as public_role_can_execute
from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'"
echo
echo "## مصدر الجسم النهائي لـapply_dn_stock_on_post"
$PSQL -d "$DB" -tAF' | ' -c "
select 'md5(prosrc) في القاعدة', md5(p.prosrc)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='apply_dn_stock_on_post'"
echo "\$ ملفات الحزمة اللي بتعرّف apply_dn_stock_on_post (بالترتيب):"
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  grep -qi 'function public\.apply_dn_stock_on_post' "supabase/migrations/$m" && echo "  - $m"
done < scripts/audits/package-migrations.txt
echo
echo "## إثبات مصدر الجسم: بصمة القاعدة = بصمة نص 01060000"
python3 - <<'PY2'
import re, hashlib, subprocess, os
f='supabase/migrations/20270101060000_tenant_isolation_stock_path.sql'
s=open(f,encoding='utf-8').read()
m=re.search(r'create or replace function public\.apply_dn_stock_on_post.*?\$function\$;', s, re.S|re.I)
body=re.search(r'\$function\$(.*?)\$function\$;', m.group(0), re.S).group(1)
h_file=hashlib.md5(body.encode()).hexdigest()
h_db=subprocess.run(['psql','-h',os.environ['PGHOST'],'-p',os.environ['PGPORT'],'-U',os.environ['PGUSER'],
  '-d',os.environ['DB_LOG'],'-X','-tA','-c',
  "select md5(prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace "
  "where n.nspname='public' and p.proname='apply_dn_stock_on_post'"],capture_output=True,text=True).stdout.strip()
print(f"  md5(نص 01060000)      = {h_file}")
print(f"  md5(prosrc في القاعدة) = {h_db}")
print(f"  مطابق؟ {'✔' if h_file==h_db else '✘'}")
PY2
echo
echo "## منح apply_dn_stock_on_post النهائية"
$PSQL -d "$DB" -tAF' | ' -c "
select coalesce(array_to_string(p.proacl,','),'DEFAULT')
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='apply_dn_stock_on_post'"
