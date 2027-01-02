#!/usr/bin/env bash
# اختبار بوابتين اعتماد الفاتورة: سلسلة الموافقات · فصل المهام · واعتماد عادي.
# الاستخدام: test_invoice_approval_gates.sh <اسم قاعدة جديدة> <القالب> [قايمة الترحيلات]
#   القايمة الافتراضية: scripts/audits/package-migrations.txt (حزمة الموجة).
#   على فرع مبني على main لوحده، مرّر قايمة بناايتك — الترحيل بيفترض إن
#   20261228194500_hdate_a_invoice_date.sql متطبق قبلها.
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1
DB=${1:?اسم قاعدة جديدة}; TPL=${2:?اسم القالب}
LIST=${3:-scripts/audits/package-migrations.txt}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"
PSQL="psql -h $PGHOST -p $PGPORT -U $PGUSER -X -q -v ON_ERROR_STOP=1 -d $DB"

echo "# اختبار بوابتين اعتماد الفاتورة"
echo "# الكوميت: $(git rev-parse HEAD)"
echo "# الشجرة : $(git rev-parse HEAD^{tree})"
echo "# الوقت  : $(date -Iseconds)"
echo "# شجرة العمل: $(if [ -z "$(git status --porcelain)" ]; then echo 'نظيفة (٠ ملف معدّل)'; else echo "معدّلة — $(git status --porcelain | wc -l) ملف"; fi)"
echo "# القالب : $TPL · القاعدة: $DB (جديدة)"
echo "# الأمر  : supabase/verification/01-invoices-core/test_invoice_approval_gates.sh $DB $TPL"
echo

psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -X -q -c "drop database if exists \"$DB\"" >/dev/null 2>&1
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -T "$TPL" "$DB"
echo "\$ createdb -T $TPL $DB"
if [ ! -f "$LIST" ]; then
  echo "✘ قايمة الترحيلات مش موجودة: $LIST"
  echo "  الترحيل ده لازم يتطبق على قاعدة **شغّالة عليها 20261228194500** — يعني بناء فيه الحزمة اللي قبله."
  echo "  مرّر مسار القايمة كوسيط تالت: $0 $DB $TPL <قايمة-الترحيلات>"
  exit 2
fi
echo "قايمة الترحيلات: $LIST"
n=0
while read -r line; do
  case "$line" in \#*|"") continue;; esac
  m=${line%% -> *}
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "supabase/migrations/$m" >/dev/null || { echo "فشل ترحيل: $m"; exit 1; }
  n=$((n+1))
done < "$LIST"
echo "ترحيلات مطبّقة: $n"
echo

echo "## الفيكستشر"
$PSQL >/dev/null <<'SQL'
insert into auth.users(id, email) values ('11111111-1111-1111-1111-111111111111','gate@test.local') on conflict do nothing;
insert into public.tenants(id, name, slug) values ('22222222-2222-2222-2222-222222222222','شركة الاختبار','gate-test') on conflict do nothing;
insert into public.warehouses(tenant_id, name, location, is_active)
  select '22222222-2222-2222-2222-222222222222','مخزن الاختبار','القاهرة', true
  where not exists (select 1 from public.warehouses where tenant_id='22222222-2222-2222-2222-222222222222' and is_active);
insert into public.customers(id, tenant_id, name) values ('33333333-3333-3333-3333-333333333333','22222222-2222-2222-2222-222222222222','عميل الاختبار') on conflict do nothing;
delete from public.user_tenants where user_id = '11111111-1111-1111-1111-111111111111';
insert into public.user_tenants(user_id, tenant_id, role, is_default)
  values ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222','admin', true);
insert into public.user_permission_items(user_id, tenant_id, item_key, allowed)
  values ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222','invoices.approve', true)
  on conflict do nothing;
SQL
echo "  مستخدم + شركة + عميل"

mk_invoice() {
  $PSQL -tAc "
  insert into public.invoices(tenant_id, customer_id, invoice_number, status, approval_status,
                              total_amount, invoice_date, created_by)
  values ('22222222-2222-2222-2222-222222222222',
          '33333333-3333-3333-3333-333333333333',
          '$1', 'draft', 'pending', 5000, current_date,
          '11111111-1111-1111-1111-111111111111')
  returning id"
}

call_approve() {
  $PSQL -tA 2>&1 <<SQL | grep -oE "(APPROVAL_CHAIN_PENDING|SOD_VIOLATION|ERROR:[^\\n]{0,90})" | head -1 | sed 's/^ERROR:  *//'
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select public.approve_invoice_posted('$1');
SQL
}

echo
echo "## (١) فاتورة محتاجة سلسلة موافقات غير مكتملة"
INV1=$(mk_invoice "GATE-1")
$PSQL >/dev/null <<'SQL'
insert into public.approval_chains(tenant_id, entity_type, amount_threshold, required_approvers, approver_roles, escalation_hours, is_active)
values ('22222222-2222-2222-2222-222222222222','invoice',0,1,'{admin}',24,true);
SQL
echo "  needs_approval(invoice, 5000) = $($PSQL -tAc "set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111'; select public.needs_approval('invoice', 5000)" 2>/dev/null || echo '—')"
r1=$(call_approve "$INV1")
echo "  النتيجة: ${r1:-<مفيش خطأ>}"
case "$r1" in APPROVAL_CHAIN_PENDING*) echo "  ✔ رفض بسلسلة الموافقات";; *) echo "  ✘ متوقع APPROVAL_CHAIN_PENDING";; esac

echo
echo "## (٢) فاتورة + قاعدة فصل مهام فعّالة"
$PSQL >/dev/null <<'SQL'
delete from public.approval_chains;
insert into public.sod_rules(tenant_id, name, conflicting_actions, is_active)
values ('22222222-2222-2222-2222-222222222222','منع الاعتماد بعد الإنشاء',
        '[{"section":"invoices","action":"approve"},{"section":"invoices","action":"create"}]'::jsonb, true);
SQL
INV2=$(mk_invoice "GATE-2")
$PSQL >/dev/null <<SQL
-- قاعدة فصل المهام بتدور على فعل متعارض مسجّل لنفس الفاعل على نفس المستند:
-- هنا القاعدة بتقول «اللي أنشأ الفاتورة مايعتمدهاش»، فالسطر المتعارض هو 'create'.
insert into public.activity_logs(user_id, action, entity_type, entity_id)
values ('11111111-1111-1111-1111-111111111111','create','invoices','$INV2');
SQL
r2=$(call_approve "$INV2")
echo "  النتيجة: ${r2:-<مفيش خطأ>}"
case "$r2" in SOD_VIOLATION*) echo "  ✔ رفض بفصل المهام";; *) echo "  ✘ متوقع SOD_VIOLATION";; esac

echo
echo "## (٣) فاتورة عادية — لازم تعدّي البوابتين"
# activity_logs جدول append-only: مابنمسحش منه. الفاتورة الجديدة ليها معرّف جديد،
# فمفيش سطر سابق عليها، وبالتالي مفيش تعارض فصل مهام عليها.
$PSQL >/dev/null <<'SQL'
delete from public.sod_rules;
SQL
INV3=$(mk_invoice "GATE-3")
r3=$(call_approve "$INV3")
echo "  النتيجة: ${r3:-<نجح>}"
case "$r3" in APPROVAL_CHAIN_PENDING*|SOD_VIOLATION*) echo "  ✘ بوابة اشتغلت غلط";; *) echo "  ✔ عدّت البوابتين (أي خطأ تاني مش من البوابات)";; esac

echo
echo "## الحكم"
ok=0
case "$r1" in APPROVAL_CHAIN_PENDING*) ok=$((ok+1));; esac
case "$r2" in SOD_VIOLATION*) ok=$((ok+1));; esac
case "$r3" in APPROVAL_CHAIN_PENDING*|SOD_VIOLATION*) ;; *) ok=$((ok+1));; esac
echo "  نجح $ok من ٣"
[ "$ok" -eq 3 ] && echo "  النتيجة: ✔" || echo "  النتيجة: ✘"
[ "$ok" -eq 3 ]
