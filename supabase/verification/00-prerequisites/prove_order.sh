#!/bin/bash
# إثبات ترتيب إجباري: زرع PURCHASE_DISCOUNT قبل توسيع القيد بيفشل، وبعده بينجح.
# الاستخدام: ./prove_order.sh <اسم_قاعدة_اختبار>
export PATH=/home/sandbox/.local/lib/python3.10/site-packages/pgserver/pginstall/bin:$PATH
DB=${1:-nazra_ord2}
P0="psql -h 127.0.0.1 -p 5434 -U postgres -d postgres -X -tA -q"
Q="psql -h 127.0.0.1 -p 5434 -U postgres -d $DB -X -tA -q"
$P0 -c "drop database if exists $DB" >/dev/null 2>&1
$P0 -c "create database $DB template postgres" >/dev/null 2>&1
TEN=$($Q -c "select id from tenants limit 1")
ACC=$($Q -c "select id from chart_of_accounts where tenant_id='$TEN' and code='4110' limit 1")

echo "١) القيد الحالي:"
$Q -c "select pg_get_constraintdef(oid) from pg_constraint where conname='posting_account_map_key_chk'" | head -1

echo "٢) زرع PURCHASE_DISCOUNT على القيد الحالي (المتوقع: فشل)"
$Q -c "insert into posting_account_map (tenant_id,posting_key,account_id) values ('$TEN','PURCHASE_DISCOUNT','$ACC')" 2>&1 | head -1

echo "٣) توسيع القيد لـ15"
$Q -c "alter table posting_account_map drop constraint posting_account_map_key_chk"
$Q -c "alter table posting_account_map add constraint posting_account_map_key_chk check (posting_key = ANY (ARRAY['AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING','INVENTORY','REVENUE','SALES_DISCOUNT','SALES_RETURNS','VAT_PAYABLE','VAT_RECEIVABLE','PURCHASE_DISCOUNT']::text[]))"

echo "٤) الزرع بعد التوسيع (المتوقع: نجاح)"
$Q -c "insert into posting_account_map (tenant_id,posting_key,account_id) values ('$TEN','PURCHASE_DISCOUNT','$ACC') returning posting_key" 2>&1 | head -1
echo "عدد المفاتيح: $($Q -c "select count(distinct posting_key) from posting_account_map")"
