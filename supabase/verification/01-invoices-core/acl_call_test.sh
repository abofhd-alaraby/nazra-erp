#!/usr/bin/env bash
# اختبار نداء فعلي — الاثنا عشر اللي اتسحب منهم PUBLIC:
#   كـauthenticated: لازم توصل لمنطقها (نجاح أو خطأ عمل) — مش permission denied.
#   كـanon:          لازم ترجع permission denied.
# الاستخدام: acl_call_test.sh <اسم قاعدة جديدة> <القالب>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}
TPL=${2:?اسم قاعدة القالب}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1"
BASE=20270101070000_acl_baseline.sql
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

OPEN_WHERE="(p.proacl is null
             or exists (select 1 from aclexplode(p.proacl) e
                        left join pg_roles ro on ro.oid = e.grantee
                        where e.privilege_type='EXECUTE' and (e.grantee = 0 or ro.rolname = 'anon')))"

echo "# اختبار نداء فعلي على الدوال اللي اتسحب منها PUBLIC"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# الخادم : $($PSQL -d postgres -tAc 'select version()')"
echo "# القالب : $TPL   ·   قاعدة القياس: $DB (جديدة)"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_call_test.sh $DB $TPL"
echo

$PSQL -d postgres -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "## البناء"
echo "\$ createdb -T $TPL $DB"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  [ "$m" = "$BASE" ] && continue
  $PSQL -d "$DB" -f "supabase/migrations/$m" >/dev/null || { echo "فشل: $m"; exit 1; }
  n=$((n+1))
done < scripts/audits/package-migrations.txt
echo "ترحيلات قبل خط الأساس: $n"

# المجموعة اللي هتتسحب — مقاسة قبل السحب
$PSQL -d "$DB" -tA -c "
  select p.proname, p.oid::regprocedure::text,
         coalesce((select string_agg('NULL::'||format_type(a.t, NULL), ', ' order by a.o)
                     from unnest(p.proargtypes::oid[]) with ordinality as a(t,o)), '')
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname='public' and $OPEN_WHERE
   order by 1" > "$TMP/revoked.txt"
echo "دوال مفتوحة قبل السحب: $(wc -l < "$TMP/revoked.txt")"
echo
echo "\$ psql -d $DB -f supabase/migrations/$BASE"
$PSQL -d "$DB" -f "supabase/migrations/$BASE" | sed -n '/ACL_BASELINE/p'
echo

echo "## الاختبار"
echo "الطريقة: \`set role <الدور>\` جوه معاملة، ثم نداء الدالة بوسائط NULL مصنّفة،"
echo "والنتيجة بتتصنّف بـSQLSTATE:"
echo "  allowed = اتنفذت · reached = رجّعت خطأ عمل (مش صلاحيات) · denied = 42501 permission denied"
echo

run_one() {
  local role=$1 sig=$2 call=$3
  $PSQL -d "$DB" -tA 2>&1 <<SQL | grep -o 'RESULT: .*' | head -1 | sed 's/^RESULT: //'
begin;
set local role $role;
do \$do\$
begin
  perform $call;
  raise notice 'RESULT: allowed';
exception
  when insufficient_privilege then raise notice 'RESULT: denied';
  when others then raise notice 'RESULT: reached — % (%)', sqlstate, sqlerrm;
end
\$do\$;
rollback;
SQL
}

printf '%-58s | %-14s | %s\n' "الدالة" "authenticated" "anon"
printf '%.0s-' {1..58}; echo -n "-+-"; printf '%.0s-' {1..14}; echo -n "-+-"; printf '%.0s-' {1..10}; echo
fail=0
while IFS='|' read -r proname sig args; do
  [ -z "${proname:-}" ] && continue
  call="public.\"$proname\"($args)"
  a=$(run_one authenticated "$sig" "$call")
  b=$(run_one anon "$sig" "$call")
  a=${a:-"NO-RESULT"}; b=${b:-"NO-RESULT"}
  printf '%-58s | %-14s | %s\n' "$sig" "$a" "$b"
  case "$a" in denied*|NO-RESULT) fail=1;; esac
  case "$b" in denied*) ;; *) fail=1;; esac
done < "$TMP/revoked.txt"
echo
echo "## الحكم"
if [ "$fail" -eq 0 ]; then
  echo "✔ كل الدوال: authenticated واصل · anon ممنوع"
else
  echo "✘ فيه دالة authenticated اتمنع، أو anon عدّى — راجع الجدول فوق"
fi
echo "النتيجة: $([ "$fail" -eq 0 ] && echo '✔' || echo '✘')"
exit "$fail"
