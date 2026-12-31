#!/bin/bash
export PATH=/home/sandbox/.local/lib/python3.10/site-packages/pgserver/pginstall/bin:$PATH
DB=nazra_cogs; P="psql -h ${PGHOST:?} -p ${PGPORT:?} -U ${PGUSER:?} -d $DB -X -tA -q"
$P -f /workspace/cogs/cogs-rollback.sql >/dev/null 2>&1
$P -f /workspace/cogs/20261231121000_cogs_invoice_cost.sql >/dev/null 2>&1
$P -f /workspace/cogs/20261231121001_cogs_approve_patch.sql >/dev/null 2>&1
$P -c "insert into auth.users (id,email,aud,role) select distinct user_id,'u-'||left(user_id::text,8)||'@t.local','authenticated','authenticated' from user_tenants on conflict do nothing" >/dev/null 2>&1
ADMIN=$($P -c "select ut.user_id from user_tenants ut join auth.users u on u.id=ut.user_id join user_roles ur on ur.user_id=ut.user_id where ut.is_default and ur.role::text in ('admin','accountant') limit 1")
TEN=$($P -c "select tenant_id from user_tenants where user_id='$ADMIN' and is_default limit 1")
CUST=$($P -c "select id from customers where tenant_id='$TEN' limit 1")
PROD=$($P -c "select id from products where tenant_id='$TEN' limit 1")
COST=$($P -c "select cost_price from products where id='$PROD'")

mk_invoice () {  # $1=number $2=product $3=qty $4=price
  local id=$($P -c "insert into invoices (tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount,created_by)
    values ('$TEN','$1','$CUST',current_date,'pending','pending',$3*$4,0,0,$3*$4,'$ADMIN') returning id")
  $P -c "insert into invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage)
         values ('$TEN','$id','$2',$3,$4,$3*$4,0)" >/dev/null 2>&1
  echo "$id"
}

echo "=== ١) فاتورة بصنف مخزوني (تكلفة الوحدة = $COST)"
INV1=$(mk_invoice 'T-COGS-1' "$PROD" 3 500)
PGOPTIONS="-c request.jwt.claims={\"sub\":\"$ADMIN\"}" $P -c "select approve_invoice_posted('$INV1')" 2>&1 | head -2 | tr '\n' ' '
echo
$P -c "select je.line_number, c.code, c.name, je.debit_amount, je.credit_amount
       from journal_entries je join journals j on j.id=je.journal_id join chart_of_accounts c on c.id=je.account_id
       where j.source_type='invoice' and j.source_id='$INV1' order by je.line_number"
echo "  متوازن؟ $($P -c "select case when sum(je.debit_amount)=sum(je.credit_amount) then 'نعم: '||sum(je.debit_amount) else 'لأ' end from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice' and j.source_id='$INV1'")"
echo "  فيه 5100 و1140؟ $($P -c "select string_agg(distinct c.code,',') from journal_entries je join journals j on j.id=je.journal_id join chart_of_accounts c on c.id=je.account_id where j.source_type='invoice' and j.source_id='$INV1' and c.code in ('5100','1140')")"

echo "=== ٢) فاتورة بضريبة (٥ سطور متوقعة)"
ID2=$($P -c "insert into invoices (tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount,created_by) values ('$TEN','T-COGS-2','$CUST',current_date,'pending','pending',1500,210,0,1710,'$ADMIN') returning id")
$P -c "insert into invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage) values ('$TEN','$ID2','$PROD',3,500,1500,0)" >/dev/null 2>&1
PGOPTIONS="-c request.jwt.claims={\"sub\":\"$ADMIN\"}" $P -c "select approve_invoice_posted('$ID2') is not null" >/dev/null 2>&1
$P -c "select je.line_number, c.code, je.debit_amount, je.credit_amount from journal_entries je join journals j on j.id=je.journal_id join chart_of_accounts c on c.id=je.account_id where j.source_type='invoice' and j.source_id='$ID2' order by je.line_number"
echo "  عدد السطور: $($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice' and j.source_id='$ID2'")"
echo "  متوازن؟ $($P -c "select case when sum(debit_amount)=sum(credit_amount) then 'نعم '||sum(debit_amount) else 'لأ' end from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice' and j.source_id='$ID2'")"

echo "=== ٣) صنف خدمة (بلا صف مخزون) — ٣ سطور بلا تكلفة"
SVC=$($P -c "insert into products (tenant_id,name,sku,cost_price,selling_price,is_active) values ('$TEN','خدمة تركيب','SVC-1',0,500,true) returning id")
ID3=$($P -c "insert into invoices (tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount,created_by) values ('$TEN','T-COGS-3','$CUST',current_date,'pending','pending',1500,210,0,1710,'$ADMIN') returning id")
$P -c "insert into invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage) values ('$TEN','$ID3','$SVC',3,500,1500,0)" >/dev/null 2>&1
echo "  سطور التكلفة من الدالة: $($P -c "select nz_invoice_cost_lines('$ID3')->>'cost'||' · سطور: '||jsonb_array_length(nz_invoice_cost_lines('$ID3')->'lines')")"
PGOPTIONS="-c request.jwt.claims={\"sub\":\"$ADMIN\"}" $P -c "select approve_invoice_posted('$ID3') is not null" >/dev/null 2>&1
echo "  سطور القيد: $($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice' and j.source_id='$ID3'")"
echo "  فيها 5100؟ $($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id join chart_of_accounts c on c.id=je.account_id where j.source_type='invoice' and j.source_id='$ID3' and c.code='5100'")"
echo "  متوازن؟ $($P -c "select case when sum(debit_amount)=sum(credit_amount) then 'نعم '||sum(debit_amount) else 'لأ' end from journal_entries je join journals j on j.id=je.journal_id where j.source_type='invoice' and j.source_id='$ID3'")"

echo "=== ٤) تحكم موجب: قيد غير متوازن لازم يترفض"
$P -c "select post_document_atomic('invoice.approved','invoice','$ID3', jsonb_build_object('tenant_id','$TEN','journal_date',current_date,'description','unbalanced','lines',jsonb_build_array(jsonb_build_object('account_code','AR','side','debit','amount',100,'memo','x'),jsonb_build_object('account_code','REVENUE','side','credit','amount',90,'memo','y'))))" 2>&1 | head -2 | tr '\n' ' '
echo
