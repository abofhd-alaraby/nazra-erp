#!/usr/bin/env bash
# إثبات إن الحارس بيرفض فتح دالة جديدة — مش بس بيقول ✔.
# الاستخدام: acl_guard_reject.sh <قاعدة موجودة عليها الحزمة>
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -d $DB"

echo "# سجل — تجربة رفض الفتح الجديد"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# القاعدة: $DB"
echo "# الأمر  : supabase/verification/01-invoices-core/acl_guard_reject.sh $DB"
echo
echo "## (٠) الحالة الأصلية"
$PSQL -c "select public.nz_assert_function_acl();" 2>&1 | grep -E "ACL_SNAPSHOT|ERROR" | sed 's/^/  /'
echo
echo "## (١) افتح دالة جديدة بـPUBLIC — لازم الحارس يفشل"
$PSQL -c "create or replace function public.probe_new_open() returns int language sql as 'select 1';
          revoke all on function public.probe_new_open() from public;
          grant execute on function public.probe_new_open() to public;" >/dev/null
out=$($PSQL -c "select public.nz_assert_function_acl();" 2>&1); rc=$?
echo "$out" | grep -E "ACL_SNAPSHOT|ERROR|DETAIL" | sed 's/^/  /'
echo "  كود الخروج: $rc — $([ "$rc" -ne 0 ] && echo '✔ رفض' || echo '✘ عدّى')"
echo
echo "## (٢) اقفل الدالة — لازم يرجع ✔"
$PSQL -c "drop function public.probe_new_open();" >/dev/null
$PSQL -c "select public.nz_assert_function_acl();" 2>&1 | grep -E "ACL_SNAPSHOT|ERROR" | sed 's/^/  /'
echo
echo "## (٣) دالة في اللقطة اتقفلت — مش سبب فشل"
if $PSQL -tAc "select 1 from public.nz_function_acl_allowlist where function_signature='user_permission_matrix(_user_id uuid)'" | grep -q 1; then
  $PSQL -c "revoke all on function public.user_permission_matrix(uuid) from public, anon;" >/dev/null 2>&1
  $PSQL -c "select public.nz_assert_function_acl();" 2>&1 | grep -E "ACL_SNAPSHOT|ERROR" | sed 's/^/  /'
else
  echo "  (الدالة مش في اللقطة على القاعدة دي — القسم ده بيتخطى)"
fi
