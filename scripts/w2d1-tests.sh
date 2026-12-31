#!/usr/bin/env bash
# W2-D1 · اختبارات نطاق الشركة في get_dashboard_overview (بلا بوابة مال — مش نطاق الحزمة)
set -uo pipefail
DB="${DB:-postgres://postgres@/postgres?host=/tmp/pg/lab}"
PSQL=(psql "$DB" -X -q -tA -v ON_ERROR_STOP=1)
TA=11111111-1111-1111-1111-111111111111; TB=22222222-2222-2222-2222-222222222222
U_ADMIN=aaaaaaaa-0000-0000-0000-000000000001
pass=0; fail=0
expect() {
  local name="$1" want="$2" sql="$3" out
  out=$(printf '%s\n' "$sql" | "${PSQL[@]}" -f - 2>&1)
  if printf '%s' "$out" | grep -Eq "$want"; then
    echo "PASS  $name"; pass=$((pass+1))
  else
    echo "FAIL  $name  got: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-160)"; fail=$((fail+1))
  fi
}
expect "T1 اللوحة بترجع للمستخدم المصرّح بلا خطأ (موجب)" 'customers_count' "begin; set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true); select public.get_dashboard_overview()::text; rollback;"
# الرفض بيتأكد من الاتنين: الـSQLSTATE (العقد الثابت) ونص الرسالة (اللي المستخدم بيشوفه).
# الدالة بترمي ERRCODE = '42501' صراحةً (insufficient_privilege) مع رسالة DASHBOARD_TENANT_MISMATCH،
# فالاختبار بيمسك الاستثناء ويطابق الاتنين مع بعض — تغيير أي واحد منهم بيفشّل الاختبار.
expect "T2 بند منتجه من شركة تانية = استثناء صريح (42501 + النص)" 'CAUGHT:42501[|]DASHBOARD_TENANT_MISMATCH' "begin;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000aa','W2-D1-1','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000aa','99999999-0000-0000-0000-000000000002',1,10,10,'$TA');
set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);
do \$\$ begin
  perform public.get_dashboard_overview();
  raise notice 'CAUGHT:NO_EXCEPTION|اللوحة عدّت من غير رفض';
exception when others then
  raise notice 'CAUGHT:%|%', SQLSTATE, SQLERRM;
end \$\$;
rollback;"
expect "T3 بند سليم من شركة الفاتورة نفسها بيعدّي (موجب)" 'customers_count' "begin;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values ('33333333-0000-0000-0000-0000000000bb','W2-D1-2','pending','pending','$TA',10,10,'88888888-0000-0000-0000-000000000001');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000bb','99999999-0000-0000-0000-000000000001',1,10,10,'$TA');
set local role authenticated; select set_config('request.jwt.claim.sub','$U_ADMIN',true);
select public.get_dashboard_overview()::text; rollback;"
echo "== النتيجة: نجح $pass · فشل $fail =="
[ "$fail" -eq 0 ]
