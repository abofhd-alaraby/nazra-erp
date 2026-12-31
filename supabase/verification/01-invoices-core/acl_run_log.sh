#!/usr/bin/env bash
# سجل تشغيل — حالة منح الدوال على بناء كامل، وإثبات إن الترحيل مابيغيّرش منح.
# الاستخدام: acl_run_log.sh <اسم قاعدة جديدة> [القالب]
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}
TPL=${2:?اسم قاعدة القالب (الاسترجاع)}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
export DB_LOG="$DB"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1"
BASE=20270101070000_acl_baseline.sql
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

ACL_SNAP="select p.proname||'('||pg_get_function_identity_arguments(p.oid)||') = '||coalesce(array_to_string(p.proacl,','),'NULL')
          from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' order by 1"

echo "# سجل تشغيل — حالة منح الدوال (لقطة، بلا سحب ولا منح)"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $($PSQL -d postgres -tAc 'select version()')"
echo "# القالب : $TPL   ·   قاعدة القياس: $DB (جديدة)"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_run_log.sh $DB $TPL"
echo
echo "## بناء القاعدة — كل الترحيلات ما عدا خط الأساس"
$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "\$ createdb -T $TPL $DB"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  [ "$m" = "$BASE" ] && continue
  $PSQL -d "$DB" -f "supabase/migrations/$m" >/dev/null || { echo "فشل: $m"; exit 1; }
  n=$((n+1))
done < scripts/audits/package-migrations.txt
echo "ترحيلات مطبّقة قبل خط الأساس: $n"
$PSQL -d "$DB" -tA -c "$ACL_SNAP" > "$TMP/acl_before.txt"
echo
echo "## تعريف «مفتوحة»"
echo "دالة public مفتوحة = \`proacl IS NULL\` (الافتراضي = PUBLIC execute)"
echo "أو فيه منح EXECUTE لـPUBLIC (grantee = 0) أو للدور 'anon' بالاسم الكامل — من aclexplode، مش ببادئة نصية."
echo
echo "## تطبيق الترحيل الأخير"
echo "\$ psql -d $DB -f supabase/migrations/$BASE"
$PSQL -d "$DB" -f "supabase/migrations/$BASE" 2>&1 | grep -E "ACL_SNAPSHOT|ERROR" | sed 's/^/  /'
$PSQL -d "$DB" -tA -c "$ACL_SNAP" > "$TMP/acl_after.txt"
echo
echo "## إثبات إن الترحيل مابيغيّرش منح — فرق proacl قبل/بعد"
python3 - "$TMP/acl_before.txt" "$TMP/acl_after.txt" <<'PY2'
import sys
def load(p):
    d={}
    for line in open(p, encoding='utf-8'):
        line=line.rstrip('\n')
        if ' = ' in line:
            k,v=line.split(' = ',1); d[k]=v
    return d
b=load(sys.argv[1]); a=load(sys.argv[2])
changed=[k for k in b if k in a and b[k]!=a[k]]
added=[k for k in a if k not in b]
removed=[k for k in b if k not in a]
print(f"  دوال قبل: {len(b)} · بعد: {len(a)}")
print(f"  منح اتغيّر: {len(changed)}")
for k in sorted(changed)[:10]: print(f"    {k}: {b[k]} -> {a[k]}")
print(f"  دوال اتضافت: {len(added)}")
for k in sorted(added): print(f"    {k}")
print(f"  دوال اتشالت: {len(removed)}")
for k in sorted(removed): print(f"    {k}")
print(f"  الحكم: {'✔ صفر تغيير منح على دوال موجودة' if not changed else '✘ فيه تغيير منح'}")
PY2
echo
echo "## حالة المنح بعد الحزمة"
total=$($PSQL -d "$DB" -tAc "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'")
echo "دوال public: $total"
$PSQL -d "$DB" -tAF' | ' -c "
select count(*) filter (where p.proacl is null) as acl_null,
       count(*) filter (where exists(select 1 from aclexplode(p.proacl) e where e.privilege_type='EXECUTE' and e.grantee=0)) as public_exec,
       count(*) filter (where exists(select 1 from aclexplode(p.proacl) e join pg_roles ro on ro.oid=e.grantee where e.privilege_type='EXECUTE' and ro.rolname='anon')) as anon_exec,
       count(*) filter (where p.proacl is null
                          or exists(select 1 from aclexplode(p.proacl) e left join pg_roles ro on ro.oid=e.grantee
                                    where e.privilege_type='EXECUTE' and (e.grantee=0 or ro.rolname='anon'))) as open_any,
       count(*) filter (where has_function_privilege('authenticated', p.oid,'EXECUTE')) as auth_can,
       count(*) filter (where has_function_privilege('anon', p.oid,'EXECUTE')) as anon_can
from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'"
echo "(الأعمدة: acl_null · public_exec · anon_exec · open_any · auth_can · anon_can)"
echo
echo "## مصدر الجسم النهائي لـapply_dn_stock_on_post"
echo "\$ psql -d $DB -c \"select md5(prosrc) ... where proname='apply_dn_stock_on_post'\""
$PSQL -d "$DB" -tAF' | ' -c "
select 'md5(prosrc) في القاعدة', md5(p.prosrc)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='apply_dn_stock_on_post'"
echo "ملفات الحزمة اللي بتعرّف الدالة (بالترتيب):"
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  grep -qi 'function public\.apply_dn_stock_on_post' "supabase/migrations/$m" && echo "  - $m"
done < scripts/audits/package-migrations.txt
echo
echo "إثبات مصدر الجسم: بصمة القاعدة = بصمة نص آخر ملف بيعرّفها"
python3 - <<'PY2'
import re, hashlib, subprocess, os
f='supabase/migrations/20270101060000_tenant_isolation_stock_path.sql'
s=open(f,encoding='utf-8').read()
m=re.search(r'create or replace function public\.apply_dn_stock_on_post.*?\$function\$;', s, re.S|re.I)
if not m:
    print("  ✘ مفيش تعريف للدالة في 01060000 — الإثبات مش منفّذ")
else:
    body=re.search(r'\$function\$(.*?)\$function\$;', m.group(0), re.S).group(1)
    h_file=hashlib.md5(body.encode()).hexdigest()
    r=subprocess.run(['psql','-h',os.environ['PGHOST'],'-p',os.environ['PGPORT'],'-U',os.environ['PGUSER'],
      '-d',os.environ['DB_LOG'],'-X','-tA','-c',
      "select md5(prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace "
      "where n.nspname='public' and p.proname='apply_dn_stock_on_post'"],capture_output=True,text=True)
    h_db=(r.stdout or '').strip()
    if r.returncode != 0 or not h_db:
        print(f"  ✘ تعذّر قراءة prosrc: {(r.stderr or '').strip()[:120]}")
    else:
        print(f"  md5(نص 01060000)      = {h_file}")
        print(f"  md5(prosrc في القاعدة) = {h_db}")
        print(f"  مطابق؟ {'✔' if h_file==h_db else '✘'}")
PY2
echo
echo "## اللقطة مقابل الواقع"
echo "صفوف اللقطة: $($PSQL -d "$DB" -tAc "select count(*) from public.nz_function_acl_allowlist")"
echo "معلّمة UNREVIEWED: $($PSQL -d "$DB" -tAc "select count(*) from public.nz_function_acl_allowlist where review_status='UNREVIEWED'")"
