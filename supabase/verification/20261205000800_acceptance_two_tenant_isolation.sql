\set ON_ERROR_STOP 1
begin;
create temp table t_res(family text, num text, note text) on commit drop;
with ins as (insert into invoices (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning invoice_number)
  insert into t_res select 'invoices', invoice_number, '' from ins;
with ins as (insert into sales_orders (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning order_number)
  insert into t_res select 'sales_orders', order_number, '' from ins;
with ins as (insert into purchase_orders (tenant_id, supplier_id) values ('a0000000-0000-0000-0000-000000000001','0fe3242f-17f5-455f-98c9-439a171d2725') returning order_number)
  insert into t_res select 'purchase_orders', order_number, '' from ins;
with ins as (insert into purchase_invoices (tenant_id, supplier_id) values ('a0000000-0000-0000-0000-000000000001','0fe3242f-17f5-455f-98c9-439a171d2725') returning invoice_number)
  insert into t_res select 'purchase_invoices', invoice_number, '' from ins;
with ins as (insert into goods_receipts (tenant_id, supplier_id, warehouse_id) values ('a0000000-0000-0000-0000-000000000001','0fe3242f-17f5-455f-98c9-439a171d2725','33b85930-46b4-4473-bde9-0ea15a92c21e') returning receipt_number)
  insert into t_res select 'goods_receipts', receipt_number, '' from ins;
with ins as (insert into delivery_notes (tenant_id, customer_id, warehouse_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86','33b85930-46b4-4473-bde9-0ea15a92c21e') returning delivery_number)
  insert into t_res select 'delivery_notes', delivery_number, '' from ins;
with ins as (insert into credit_notes (tenant_id, invoice_id, customer_id) values ('a0000000-0000-0000-0000-000000000001',(select id from invoices where tenant_id='a0000000-0000-0000-0000-000000000001' order by created_at limit 1),'dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning credit_note_number)
  insert into t_res select 'credit_notes', credit_note_number, '' from ins;
with ins as (insert into payments (tenant_id, customer_id, amount) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86', 10) returning payment_number)
  insert into t_res select 'payments', payment_number, '' from ins;
with ins as (insert into expenses (tenant_id, amount, payment_method) values ('a0000000-0000-0000-0000-000000000001',10,'cash') returning expense_number)
  insert into t_res select 'expenses', expense_number, '' from ins;
insert into cash_registers (tenant_id, name) values ('a0000000-0000-0000-0000-000000000001','zz-test-register');
with ins as (insert into cash_transactions (tenant_id, register_id, transaction_type, amount, balance_after) values ('a0000000-0000-0000-0000-000000000001',(select id from cash_registers where name='zz-test-register' limit 1),'income',10,10) returning transaction_number)
  insert into t_res select 'cash_transactions', transaction_number, '' from ins;
with ins as (insert into journals (tenant_id, fiscal_period_id, journal_date) values ('a0000000-0000-0000-0000-000000000001','3eb65419-a673-4144-bd76-c7f75b90c804', current_date) returning journal_number)
  insert into t_res select 'journals', journal_number, '' from ins;
with ins as (insert into journals (tenant_id, fiscal_period_id, journal_date, journal_number) values ('a0000000-0000-0000-0000-000000000001','3eb65419-a673-4144-bd76-c7f75b90c804', current_date, 'REV-') returning journal_number)
  insert into t_res select 'journals(reversal)', journal_number, '' from ins;
with ins as (insert into journals (tenant_id, fiscal_period_id, journal_date, journal_number) values ('a0000000-0000-0000-0000-000000000001','3eb65419-a673-4144-bd76-c7f75b90c804', current_date, 'JV-') returning journal_number)
  insert into t_res select 'journals(opening)', journal_number, '' from ins;
with ins as (insert into quotes (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quote_number)
  insert into t_res select 'quotes#1', quote_number, '' from ins;
with ins as (insert into quotes (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quote_number)
  insert into t_res select 'quotes#2', quote_number, '' from ins;
with ins as (insert into quotes (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quote_number)
  insert into t_res select 'quotes#3', quote_number, '' from ins;
with ins as (insert into quotes (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quote_number)
  insert into t_res select 'quotes#4', quote_number, '' from ins;
with ins as (insert into quotes (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quote_number)
  insert into t_res select 'quotes#5', quote_number, '' from ins;
with ins as (insert into quotations (tenant_id, customer_id) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning quotation_number)
  insert into t_res select 'quotations', quotation_number, '' from ins;
-- tenant isolation: same prefix, other tenant
with ins as (insert into invoices (tenant_id, customer_id) values ('b5e4cdad-474d-45a9-a1ff-16162da5a093', 'dae3d5e0-d592-4866-b1c5-6096f3f49c86') returning invoice_number)
  insert into t_res select 'invoices@tenantB', invoice_number, 'isolation' from ins;
-- hand-written number must be preserved
with ins as (insert into invoices (tenant_id, customer_id, invoice_number) values ('a0000000-0000-0000-0000-000000000001','dae3d5e0-d592-4866-b1c5-6096f3f49c86','ZZ-HAND-9') returning invoice_number)
  insert into t_res select 'invoices(hand-written)', invoice_number, 'preserved' from ins;
select family, num, note,
  case when num ~ '^(INV|SO|PO|PINV|GR|DN|CN|PAY|EXP|TXN|QT|JRN|REV|JV)-2026-[0-9]{5}$' then 'OK'
       when num = 'ZZ-HAND-9' then 'OK-preserved' else 'BAD' end as verdict
from t_res order by family;
rollback;
