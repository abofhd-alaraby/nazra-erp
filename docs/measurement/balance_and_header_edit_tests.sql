-- ROLLBACK-only measurements, test tenant, ZZ-CTRL rows. 2026-12-04.
-- Part 1: how customer balance reacts to insert / void_invoice / direct status update / credit note.
-- Part 2: the UPDATE the order/quotation forms build on save (status resent, created_by, totals) against a COMPLETED document.
begin;
\set T '''a0000000-0000-0000-0000-000000000001'''
insert into customers(tenant_id,name) values (:T,'ZZ-CTRL-balance') ;
create temp table fx as select id cid from customers where name='ZZ-CTRL-balance';
select 'P1 customer balance at start', current_balance from customers where id=(select cid from fx);
insert into invoices(tenant_id,invoice_number,customer_id,status,payment_status,subtotal,total_amount,paid_amount,created_by)
 select :T,'ZZ-CTRL-INV-1',cid,'approved','pending',1000,1000,0,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2' from fx;
insert into invoices(tenant_id,invoice_number,customer_id,status,payment_status,subtotal,total_amount,paid_amount,created_by)
 select :T,'ZZ-CTRL-INV-2',cid,'approved','pending',1000,1000,0,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2' from fx;
select 'P1 after two 1000 invoices (expect 2000, trigger fires once per insert)', current_balance from customers where id=(select cid from fx);
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true);
set local role authenticated;
select 'P1 void_invoice(INV-1) result', left(public.void_invoice((select id from invoices where invoice_number='ZZ-CTRL-INV-1'),'ZZ-CTRL')::text,60);
reset role;
select 'P1 after void_invoice (balance)', current_balance from customers where id=(select cid from fx);
update invoices set status='cancelled' where invoice_number='ZZ-CTRL-INV-2';
select 'P1 after direct status=cancelled on INV-2 (balance)', current_balance from customers where id=(select cid from fx);
-- credit note 300 on a fresh invoice
insert into invoices(tenant_id,invoice_number,customer_id,status,payment_status,subtotal,total_amount,paid_amount,created_by)
 select :T,'ZZ-CTRL-INV-3',cid,'approved','pending',1000,1000,0,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2' from fx;
select 'P1 balance before credit note', current_balance from customers where id=(select cid from fx);
insert into credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status,created_by)
 select :T,'ZZ-CTRL-CN-1',(select id from invoices where invoice_number='ZZ-CTRL-INV-3'),cid,300,'draft','f8460ec5-42df-4b3e-822c-7e1acb9e1be2' from fx;
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
  begin perform public.confirm_credit_note((select id from credit_notes where credit_note_number='ZZ-CTRL-CN-1')); raise notice 'confirm_credit_note: ok';
  exception when others then raise notice 'confirm_credit_note: % %', sqlstate, left(sqlerrm,120); end;
end $$;
reset role;
select 'P1 after confirm_credit_note 300 (balance)', current_balance from customers where id=(select cid from fx);

-- Part 2: forms
insert into sales_orders(tenant_id,order_number,customer_id,status,subtotal,total_amount,created_by,notes)
 select :T,'ZZ-CTRL-SO-1',cid,'completed',500,500,'61f80fbb-3081-4a56-8a67-5c246efb2721','orig' from fx;
insert into purchase_orders(tenant_id,order_number,supplier_id,status,subtotal,total_amount,created_by,notes)
 values (:T,'ZZ-CTRL-PO-1','0fe3242f-17f5-455f-98c9-439a171d2725','completed',700,700,'61f80fbb-3081-4a56-8a67-5c246efb2721','orig');
insert into quotations(tenant_id,quotation_number,customer_id,status,subtotal,total_amount,created_by,notes)
 select :T,'ZZ-CTRL-QT-1',cid,'approved',900,900,'61f80fbb-3081-4a56-8a67-5c246efb2721','orig' from fx;
create temp table before_s as select 'SO' k,status::text s,created_by::text cb,total_amount::text t from sales_orders where order_number='ZZ-CTRL-SO-1'
 union all select 'PO',status::text,created_by::text,total_amount::text from purchase_orders where order_number='ZZ-CTRL-PO-1'
 union all select 'QT',status::text,created_by::text,total_amount::text from quotations where quotation_number='ZZ-CTRL-QT-1';
-- the form UPDATE as the SALES user (342bf2d6): notes only changed, header resent with status pending/draft, created_by = current user, totals recomputed (here 999 to show the total is client-controlled)
select set_config('request.jwt.claims','{"sub":"342bf2d6-cc17-4fec-b27f-e83c767912ea","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
  begin update sales_orders set notes='edited', status='pending', created_by='342bf2d6-cc17-4fec-b27f-e83c767912ea', subtotal=999, total_amount=999 where order_number='ZZ-CTRL-SO-1'; raise notice 'SO update rows: %', (select count(*) from sales_orders where order_number='ZZ-CTRL-SO-1' and notes='edited'); exception when others then raise notice 'SO update: % %', sqlstate, left(sqlerrm,100); end;
  begin update purchase_orders set notes='edited', status='pending', created_by='342bf2d6-cc17-4fec-b27f-e83c767912ea', subtotal=999, total_amount=999 where order_number='ZZ-CTRL-PO-1'; raise notice 'PO update rows: %', (select count(*) from purchase_orders where order_number='ZZ-CTRL-PO-1' and notes='edited'); exception when others then raise notice 'PO update: % %', sqlstate, left(sqlerrm,100); end;
  begin update quotations set notes='edited', status='draft', created_by='342bf2d6-cc17-4fec-b27f-e83c767912ea', subtotal=999, total_amount=999 where quotation_number='ZZ-CTRL-QT-1'; raise notice 'QT update rows: %', (select count(*) from quotations where quotation_number='ZZ-CTRL-QT-1' and notes='edited'); exception when others then raise notice 'QT update: % %', sqlstate, left(sqlerrm,100); end;
end $$;
reset role;
select b.k, b.s status_before, b.cb created_by_before, b.t total_before,
  a.s status_after, a.cb created_by_after, a.t total_after
from before_s b join (select 'SO' k,status::text s,created_by::text cb,total_amount::text t from sales_orders where order_number='ZZ-CTRL-SO-1'
 union all select 'PO',status::text,created_by::text,total_amount::text from purchase_orders where order_number='ZZ-CTRL-PO-1'
 union all select 'QT',status::text,created_by::text,total_amount::text from quotations where quotation_number='ZZ-CTRL-QT-1') a using (k) order by 1;
-- can the (now pending) order be converted, with and without an existing invoice
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true);
set local role authenticated;
do $$ declare r jsonb; begin
  begin perform public.convert_order_to_invoice((select id from sales_orders where order_number='ZZ-CTRL-SO-1')); raise notice 'convert pending SO (no invoice yet): ok %', left(r::text,80); exception when others then raise notice 'convert pending SO: % %', sqlstate, left(sqlerrm,100); end;
  begin perform public.convert_order_to_invoice((select id from sales_orders where order_number='ZZ-CTRL-SO-1')); raise notice 'second convert: ok (BAD) %', left(r::text,80); exception when others then raise notice 'second convert: % %', sqlstate, left(sqlerrm,100); end;
end $$;
reset role;
rollback;
select 'after rollback ZZ-CTRL rows', (select count(*) from customers where name like 'ZZ-CTRL%') + (select count(*) from invoices where invoice_number like 'ZZ-CTRL%') + (select count(*) from sales_orders where order_number like 'ZZ-CTRL%');

-- Part 3: order with items, completed, with and without an existing invoice; edit by form UPDATE as accountant for PO; convert afterwards
begin;
insert into customers(tenant_id,name) values ('a0000000-0000-0000-0000-000000000001','ZZ-CTRL-p3');
insert into sales_orders(tenant_id,order_number,customer_id,status,subtotal,total_amount,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-SO-A',id,'completed',500,500,'61f80fbb-3081-4a56-8a67-5c246efb2721' from customers where name='ZZ-CTRL-p3';
insert into sales_order_items(order_id,product_id,quantity,unit_price,total_price,tenant_id) select id,'bbbfcc77-1eb8-4dcc-ad92-a74071f2a0a3',1,500,500,tenant_id from sales_orders where order_number='ZZ-CTRL-SO-A';
insert into sales_orders(tenant_id,order_number,customer_id,status,subtotal,total_amount,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-SO-B',id,'completed',500,500,'61f80fbb-3081-4a56-8a67-5c246efb2721' from customers where name='ZZ-CTRL-p3';
insert into sales_order_items(order_id,product_id,quantity,unit_price,total_price,tenant_id) select id,'bbbfcc77-1eb8-4dcc-ad92-a74071f2a0a3',1,500,500,tenant_id from sales_orders where order_number='ZZ-CTRL-SO-B';
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true);
set local role authenticated;
do $$ declare r jsonb; begin
  -- A: convert while completed -> invoice; then the same order edited back to pending by the form; second convert
  begin perform public.convert_order_to_invoice((select id from sales_orders where order_number='ZZ-CTRL-SO-A')); raise notice 'P3 A convert completed SO: ok'; exception when others then raise notice 'P3 A convert completed SO: % %', sqlstate, left(sqlerrm,100); end;
  update sales_orders set status='pending', notes='edited' where order_number='ZZ-CTRL-SO-A';
  raise notice 'P3 A status after form edit: %', (select status from sales_orders where order_number='ZZ-CTRL-SO-A');
  begin perform public.convert_order_to_invoice((select id from sales_orders where order_number='ZZ-CTRL-SO-A')); raise notice 'P3 A second convert after edit: ok (BAD)'; exception when others then raise notice 'P3 A second convert after edit: % %', sqlstate, left(sqlerrm,100); end;
  -- B: a completed order that has NO invoice can be converted today (no check of approved)
  begin perform public.convert_order_to_invoice((select id from sales_orders where order_number='ZZ-CTRL-SO-B')); raise notice 'P3 B convert completed SO without invoice: ok'; exception when others then raise notice 'P3 B: % %', sqlstate, left(sqlerrm,100); end;
end $$;
reset role;
select 'P3 invoices linked to SO-A / SO-B', (select count(*) from invoices where order_id=(select id from sales_orders where order_number='ZZ-CTRL-SO-A')), (select count(*) from invoices where order_id=(select id from sales_orders where order_number='ZZ-CTRL-SO-B'));
-- PO edit as accountant (61f80fbb) and as warehouse (40d32370)
insert into purchase_orders(tenant_id,order_number,supplier_id,status,subtotal,total_amount,created_by) values ('a0000000-0000-0000-0000-000000000001','ZZ-CTRL-PO-2','0fe3242f-17f5-455f-98c9-439a171d2725','completed',700,700,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2');
select set_config('request.jwt.claims','{"sub":"61f80fbb-3081-4a56-8a67-5c246efb2721","role":"authenticated"}',true);
set local role authenticated;
update purchase_orders set notes='edited', status='pending', created_by='61f80fbb-3081-4a56-8a67-5c246efb2721', total_amount=999 where order_number='ZZ-CTRL-PO-2';
reset role;
select 'P3 PO-2 after accountant form UPDATE', status, created_by, total_amount from purchase_orders where order_number='ZZ-CTRL-PO-2';
select set_config('request.jwt.claims','{"sub":"40d32370-ce7b-40f4-86f4-392690e549bf","role":"authenticated"}',true);
set local role authenticated;
update purchase_orders set notes='edited2', status='cancelled' where order_number='ZZ-CTRL-PO-2';
reset role;
select 'P3 PO-2 after warehouse UPDATE', status, notes from purchase_orders where order_number='ZZ-CTRL-PO-2';
rollback;
