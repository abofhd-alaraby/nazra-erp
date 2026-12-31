#!/bin/bash
export PATH=/home/sandbox/.local/lib/python3.10/site-packages/pgserver/pginstall/bin:$PATH
DB=nazra_clean; P="psql -h ${PGHOST:?} -p ${PGPORT:?} -U ${PGUSER:?} -d $DB -X -tA -q"
run() {
  INV=$($P -c "select i.id from invoices i where i.status='approved' and not exists (select 1 from payments p where p.invoice_id=i.id) limit 1")
  CUST=$($P -c "select customer_id from invoices where id='$INV'")
  TEN=$($P -c "select tenant_id from invoices where id='$INV'")
  $P -c "delete from payments where payment_number like 'T-LU-%'" >/dev/null 2>&1
  $P -c "set_config('app.paid_writer','1',true)" >/dev/null 2>&1
  $P -c "update invoices set paid_amount=0, payment_status='pending' where id='$INV'" 2>&1 | grep -i error
  # جلسة أ: دفعة ١٠٠ وتنام ٣ ثواني
  $P -c "begin; insert into payments (tenant_id,invoice_id,customer_id,payment_number,amount,payment_method,payment_date) values ('$TEN','$INV','$CUST','T-LU-A',100,'cash',current_date); select pg_sleep(3); commit;" >/tmp/lu-a.log 2>&1 &
  sleep 0.8
  # جلسة ب: دفعة ٥٠ في نفس اللحظة
  $P -c "insert into payments (tenant_id,invoice_id,customer_id,payment_number,amount,payment_method,payment_date) values ('$TEN','$INV','$CUST','T-LU-B',50,'cash',current_date);" >/tmp/lu-b.log 2>&1
  wait
  echo "  مجموع الدفعات = $($P -c "select coalesce(sum(amount),0) from payments where invoice_id='$INV' and payment_number like 'T-LU-%'")"
  echo "  paid_amount المسجّل = $($P -c "select paid_amount from invoices where id='$INV'")"
  grep -i error /tmp/lu-a.log /tmp/lu-b.log | head -3
}
echo "=== بالحزمة"
$P -f /workspace/h08c/20261228204000_h08c_amount_locks.sql >/dev/null 2>&1
run
echo "=== بلا الحزمة (الأصل)"
$P -f /workspace/h08c/h08c-rollback.sql >/dev/null 2>&1
run
$P -f /workspace/h08c/20261228204000_h08c_amount_locks.sql >/dev/null 2>&1
