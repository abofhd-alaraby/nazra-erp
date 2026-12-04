-- Regression suite for posting and the writer flag. Run inside a transaction that is ROLLED BACK (ZZ-CTRL fixtures only, test tenant).
-- Run it with FIX-088/089/089a/089b/091 applied (from docs/measurement: psql -f regression_writers.sql).
-- Expected: every function row ok/true with flag = its own name, EXCEPT merge_customers_atomic (ERR 42883 uuid = text until its separate fix);
-- the last query lists would_reject_* rows: the only legitimate one is the fixture insert of an 'accepted' quote (postgres, no writer).
-- Written 2026-12-04 ~14:20 Cairo.
begin;
create temp table res(fn text, outcome text, flag text); grant all on res to authenticated, service_role;
create temp table ids(k text, v uuid); grant all on ids to authenticated, service_role;
insert into ids select 'cust', id from customers where tenant_id='a0000000-0000-0000-0000-000000000001' order by id limit 1;
insert into ids select 'cust2', id from customers where tenant_id='a0000000-0000-0000-0000-000000000001' order by id offset 1 limit 1;
insert into ids select 'wh', id from warehouses where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
insert into ids select 'prod', id from products where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
insert into ids select 'sup', id from suppliers where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
-- fixtures
insert into purchase_invoices(tenant_id,invoice_number,supplier_id,total_amount,subtotal,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-PI89',(select v from ids where k='sup'),10,10,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
insert into purchase_invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) select 'a0000000-0000-0000-0000-000000000001',id,(select v from ids where k='prod'),1,10,10 from purchase_invoices where invoice_number='ZZ-CTRL-PI89';
insert into goods_receipts(tenant_id,receipt_number,supplier_id,warehouse_id,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-GR89',(select v from ids where k='sup'),(select v from ids where k='wh'),'f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
insert into goods_receipt_items(tenant_id,receipt_id,product_id,received_qty) select 'a0000000-0000-0000-0000-000000000001',id,(select v from ids where k='prod'),3 from goods_receipts where receipt_number='ZZ-CTRL-GR89';
insert into delivery_notes(tenant_id,delivery_number,customer_id,warehouse_id,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-DN89',(select v from ids where k='cust'),(select v from ids where k='wh'),'f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
insert into delivery_note_items(tenant_id,delivery_id,product_id,ordered_qty,delivered_qty) select 'a0000000-0000-0000-0000-000000000001',id,(select v from ids where k='prod'),1,2 from delivery_notes where delivery_number='ZZ-CTRL-DN89';
insert into credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-CN89','3d1f43d3-f9c8-4630-98cf-008f47e6f924',(select customer_id from invoices where id='3d1f43d3-f9c8-4630-98cf-008f47e6f924'),'f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
insert into credit_note_items(credit_note_id,product_id,quantity,unit_price,total_price) select id,(select v from ids where k='prod'),1,5,5 from credit_notes where credit_note_number='ZZ-CTRL-CN89';
insert into quotes(tenant_id,quote_number,customer_id,status,subtotal,total_amount,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-Q89',(select v from ids where k='cust'),'accepted',10,10,'f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
insert into quote_items(tenant_id,quote_id,product_id,quantity,unit_price,total_price) select 'a0000000-0000-0000-0000-000000000001',id,(select v from ids where k='prod'),1,10,10 from quotes where quote_number='ZZ-CTRL-Q89';
insert into payments(tenant_id,payment_number,customer_id,invoice_id,amount,payment_method,created_by) select 'a0000000-0000-0000-0000-000000000001','ZZ-CTRL-PAY89',(select customer_id from invoices where id='3d1f43d3-f9c8-4630-98cf-008f47e6f924'),'3d1f43d3-f9c8-4630-98cf-008f47e6f924',10,'cash','f8460ec5-42df-4b3e-822c-7e1acb9e1be2';
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true);
set local role authenticated;
do $$
declare o uuid; i uuid; d uuid; r jsonb;
  procedure_dummy int;
begin
  -- helper pattern: run, record outcome and flag
  perform set_config('app.writer','',true);
  begin r := public.post_purchase_invoice((select id from purchase_invoices where invoice_number='ZZ-CTRL-PI89')); insert into res values('post_purchase_invoice', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('post_purchase_invoice','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.post_delivery_note((select id from delivery_notes where delivery_number='ZZ-CTRL-DN89')); insert into res values('post_delivery_note', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('post_delivery_note','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.cancel_delivery_note((select id from delivery_notes where delivery_number='ZZ-CTRL-DN89'),'ZZ-CTRL reason'); insert into res values('cancel_delivery_note', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('cancel_delivery_note','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.post_goods_receipt((select id from goods_receipts where receipt_number='ZZ-CTRL-GR89')); insert into res values('post_goods_receipt', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('post_goods_receipt','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.cancel_goods_receipt((select id from goods_receipts where receipt_number='ZZ-CTRL-GR89'),'ZZ-CTRL reason'); insert into res values('cancel_goods_receipt', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('cancel_goods_receipt','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.confirm_credit_note((select id from credit_notes where credit_note_number='ZZ-CTRL-CN89')); insert into res values('confirm_credit_note', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('confirm_credit_note','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.cancel_credit_note((select id from credit_notes where credit_note_number='ZZ-CTRL-CN89')); insert into res values('cancel_credit_note', coalesce(r->>'success','?')||' '||coalesce(r->>'error',''), current_setting('app.writer',true)); exception when others then insert into res values('cancel_credit_note','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin o := public.convert_quote_to_order((select id from quotes where quote_number='ZZ-CTRL-Q89')); insert into res values('convert_quote_to_order','ok',current_setting('app.writer',true)); exception when others then insert into res values('convert_quote_to_order','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin i := public.convert_order_to_invoice(o); insert into res values('convert_order_to_invoice','ok',current_setting('app.writer',true)); exception when others then insert into res values('convert_order_to_invoice','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin d := public.convert_invoice_to_delivery(i,(select v from ids where k='wh')); insert into res values('convert_invoice_to_delivery','ok',current_setting('app.writer',true)); exception when others then insert into res values('convert_invoice_to_delivery','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin perform public.void_invoice('e1e3047f-a687-4d34-b3bf-ef9106c9289b','ZZ-CTRL void'); insert into res values('void_invoice','ok',current_setting('app.writer',true)); exception when others then insert into res values('void_invoice','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin delete from payments where payment_number='ZZ-CTRL-PAY89'; insert into res values('reverse_payment_on_delete','ok',current_setting('app.writer',true)); exception when others then insert into res values('reverse_payment_on_delete','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
  perform set_config('app.writer','',true);
  begin r := public.merge_customers_atomic((select v from ids where k='cust'),(select v from ids where k='cust2')); insert into res values('merge_customers_atomic','ok '||left(r::text,40),current_setting('app.writer',true)); exception when others then insert into res values('merge_customers_atomic','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
end $$;
reset role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
do $$ begin
  perform set_config('app.writer','',true);
  begin perform public.post_document_atomic('ZZ-CTRL-SMOKE','invoice','3d1f43d3-f9c8-4630-98cf-008f47e6f924'::uuid, jsonb_build_object('tenant_id','a0000000-0000-0000-0000-000000000001','description','ZZ-CTRL-SMOKE','lines', jsonb_build_array(jsonb_build_object('account_code','1130','side','debit','amount',250), jsonb_build_object('account_code','4000','side','credit','amount',250)))); insert into res values('post_document_atomic','ok',current_setting('app.writer',true)); exception when others then insert into res values('post_document_atomic','ERR '||sqlstate||' '||left(sqlerrm,70), current_setting('app.writer',true)); end;
end $$;
reset role;
select fn, outcome, flag from res order by fn;
select tbl, op, db_user, writer, new_vals from private.state_log where verdict like 'would_reject%';
rollback;
