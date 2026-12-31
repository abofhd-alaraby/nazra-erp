#!/usr/bin/env bash
# سجل أثر — يربط كل رقم بشجرة وأمر وقاعدة ومخرج خام.
# بيقيس: (أ) هل سحب PUBLIC بيضرّ المستدعي الشرعي؟
#         (ب) هل المجموعة اللي السحب لمستهما = المجموعة اللي الحارس كان شايفها قبله؟
# الاستخدام: acl_impact.sh <اسم قاعدة جديدة> <القالب>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}
TPL=${2:?اسم قاعدة القالب (الاسترجاع)}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1"
BASE=20270101070000_acl_baseline.sql
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# شرط الحارس بالحرف
OPEN_WHERE="(p.proacl is null
             or exists (select 1 from aclexplode(p.proacl) e
                        left join pg_roles ro on ro.oid = e.grantee
                        where e.privilege_type = 'EXECUTE'
                          and (e.grantee = 0 or ro.rolname = 'anon')))"
OPEN_NAMES="select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
            from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and $OPEN_WHERE
            order by 1"
ACL_SNAP="select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' || ' = ' || coalesce(array_to_string(p.proacl,','),'NULL')
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname='public' order by 1"
ANON_NAMES="select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'EXECUTE')
            order by 1"
AUTH_NAMES="select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' 
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'EXECUTE')
            order by 1"

# بصمة مجموعة أسماء: نفس بناء md5(string_agg(sig, ',' order by sig)) — الأسماء مرتبة مسبقًا
fp_of_file() {
  local f=$1 c
  c=$(wc -l < "$f")
  if [ "$c" -eq 0 ]; then echo "0 | EMPTY"; return; fi
  echo "$c | $(paste -sd, "$f" | tr -d '\n' | md5sum | cut -d' ' -f1)"
}

echo "# سجل أثر — أثر سحب PUBLIC على المستدعي الشرعي، وعلاقة السحب بمجموعة الحارس"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $($PSQL -d postgres -tAc 'select version()')"
echo "# القالب : $TPL   ·   قاعدة القياس: $DB (جديدة)"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_impact.sh $DB $TPL"
echo
echo "## تعريف «مفتوحة» — بالحرف من الحارس"
echo "دالة public مفتوحة = \`proacl IS NULL\` (الافتراضي = PUBLIC execute)"
echo "أو فيه منح EXECUTE لـPUBLIC (grantee = 0) أو للدور 'anon' بالاسم الكامل — من aclexplode، مش ببادئة نصية."
echo "المطابقة بالاسم الكامل: دور اسمه 'anon_readonly' مش هيتحسب 'anon'."
echo

echo "## بناء القاعدة — كل الترحيلات ما عدا خط الأساس"
$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "\$ createdb -T $TPL $DB"
echo "\$ psql -d $DB -f supabase/migrations/<كل ملف في package-migrations.txt بالترتيب، ما عدا $BASE>"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  [ "$m" = "$BASE" ] && continue
  $PSQL -d "$DB" -f "supabase/migrations/$m" >/dev/null || { echo "فشل: $m"; exit 1; }
  n=$((n+1))
done < scripts/audits/package-migrations.txt
echo "ترحيلات مطبّقة قبل خط الأساس: $n"
echo

echo "## (١) استعلام الحارس — قبل خط الأساس (٢٠ ترحيل)"
echo "\$ psql -d $DB -c \"<دوال public المفتوحة>\""
$PSQL -d "$DB" -tA -c "$OPEN_NAMES" > "$TMP/open_before.txt"
cat "$TMP/open_before.txt"
echo "البصمة (عدد | md5): $(fp_of_file "$TMP/open_before.txt")"
$PSQL -d "$DB" -tA -c "$ACL_SNAP" > "$TMP/acl_before.txt"
$PSQL -d "$DB" -tA -c "$AUTH_NAMES" > "$TMP/auth_before.txt"
$PSQL -d "$DB" -tA -c "$ANON_NAMES" > "$TMP/anon_before.txt"
echo

echo "## (٢) تطبيق خط الأساس وقراءة القيمة المرجعة"
echo "\$ psql -d $DB -f supabase/migrations/$BASE"
$PSQL -d "$DB" -f "supabase/migrations/$BASE" | sed -n '/nz_apply_acl_baseline/,+2p'
echo

echo "## (٣) استعلام الحارس — بعد خط الأساس (٢١ ترحيل)"
$PSQL -d "$DB" -tA -c "$OPEN_NAMES" > "$TMP/open_after.txt"
echo "الأسماء: $(if [ -s "$TMP/open_after.txt" ]; then cat "$TMP/open_after.txt"; else echo 'فاضي'; fi)"
echo "البصمة: $(fp_of_file "$TMP/open_after.txt")"
echo

echo "## (٤) المجموعة اللي السحب لمستها فعلًا — بفرق لقطة proacl قبل/بعد (مقاسة، مش مفترضة)"
$PSQL -d "$DB" -tA -c "$ACL_SNAP" > "$TMP/acl_after.txt"
# أسماء موجودة في اللقطتين، تغيّر منحها
join -t' ' <(sort "$TMP/acl_before.txt") <(sort "$TMP/acl_after.txt") 2>/dev/null >/dev/null
awk 'NR==FNR{before[$0]=1; next} {if ($0 in before) seen[$0]=1}' "$TMP/acl_before.txt" "$TMP/acl_after.txt" >/dev/null
python3 - "$TMP/acl_before.txt" "$TMP/acl_after.txt" "$TMP/changed.txt" <<'PY'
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
open(sys.argv[3],'w',encoding='utf-8').write('\n'.join(sorted(changed))+('\n' if changed else ''))
PY
cat "$TMP/changed.txt"
echo "البصمة: $(fp_of_file "$TMP/changed.txt")"
echo
echo "مقارنة (١) و(٤) — هل اللي اتسحب = اللي الحارس كان شايفه؟ $(if [ -s "$TMP/changed.txt" ] && diff -q <(sort "$TMP/open_before.txt") <(sort "$TMP/changed.txt") >/dev/null; then echo 'متطابقتان بالاسم والتوقيع ✔'; else echo 'مختلفتان ✘'; diff <(sort "$TMP/open_before.txt") <(sort "$TMP/changed.txt"); fi)"
echo

echo "## (٥) منح المجموعة (٤) بعد السحب"
echo "\$ psql -d $DB -c \"<proacl للدوال اللي اتغيّر منحها>\""
if [ -s "$TMP/changed.txt" ]; then
  $PSQL -d "$DB" -tAF' | ' -c "
  select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
         coalesce(array_to_string(p.proacl,','),'DEFAULT'),
         has_function_privilege('authenticated', p.oid, 'EXECUTE'),
         has_function_privilege('anon', p.oid, 'EXECUTE')
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' in ($(sed "s/.*/'&'/" "$TMP/changed.txt" | paste -sd, -))
  order by 1"
fi
echo "(العمودان الأخيران: auth_can · anon_can — t/f)"
echo

echo "## (٦) مجموعة ما يقدر عليه authenticated — بالبصمة (اسم + توقيع)، مش بالعدد"
$PSQL -d "$DB" -tA -c "$AUTH_NAMES" > "$TMP/auth_after.txt"
$PSQL -d "$DB" -tA -c "$ANON_NAMES" > "$TMP/anon_after.txt"
echo "قبل خط الأساس: $(fp_of_file "$TMP/auth_before.txt")"
echo "بعد خط الأساس: $(fp_of_file "$TMP/auth_after.txt")"
lost=$(comm -23 "$TMP/auth_before.txt" "$TMP/auth_after.txt")
echo "الدوال اللي بقت ممنوعة على authenticated: $(if [ -z "$lost" ]; then echo 'صفر'; else echo; echo "$lost"; fi)"
echo "البصمتان متساويتان؟ $(if [ "$(fp_of_file "$TMP/auth_before.txt")" = "$(fp_of_file "$TMP/auth_after.txt")" ]; then echo 'أيوة — نفس المجموعة بالاسم والتوقيع ✔'; else echo 'لأ ✘'; fi)"
echo

echo "## (٧) البحث النصي في الواجهة"
echo "الأمر: grep -rn -E '<الأسماء المسحوبة>' src/ supabase/functions/"
echo "الملفات المفحوصة: src/ = $(find src -type f 2>/dev/null | wc -l) ملف · supabase/functions/ = $(find supabase/functions -type f 2>/dev/null | wc -l) ملف"
echo "المخرج (عدد الأسطر المطابقة):"
while read -r sig; do
  [ -z "$sig" ] && continue
  fn=${sig%%(*}
  printf '  %-26s %s\n' "$fn" "$(grep -rn "$fn" src/ supabase/functions/ 2>/dev/null | wc -l)"
done < "$TMP/changed.txt"
echo "الأسطر المطابقة (المسار:السطر) لو فيه:"
while read -r sig; do
  [ -z "$sig" ] && continue
  fn=${sig%%(*}
  grep -rn "$fn" src/ supabase/functions/ 2>/dev/null | sed "s|^|  |"
done < "$TMP/changed.txt"
echo "أسماء RPC مبنية نصًا في src/: $(grep -rnE "rpc\(\s*[\`\"'][^\`\"']*\\\$\{|rpc\([a-zA-Z_]+ *\+" src/ 2>/dev/null | wc -l)"
echo
echo "## حدّ القياس"
echo "١. البحث النصي بيثبت إن الاسم مش مكتوب في الواجهة — مش إنها مش بتنادي عليه بطريق غير مباشر."
echo "٢. الدوال دي داخلية وبتتنادى من دوال SQL تانية بـSECURITY DEFINER (بصلاحيات المالك)."
echo "٣. المجموعات اتقاست بالبصمة على **اسم الدالة + توقيعها** (pg_get_function_identity_arguments) مرتبة، مفصولة بفاصلة."
