select now() at time zone 'Africa/Cairo';
begin;
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare n int; res text:=''; begin
 begin delete from purchase_invoice_items where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; res:=res||' posted_PI_items_del='||n; exception when others then res:=res||' posted_PI_items_del='||sqlstate; end;
 begin delete from purchase_order_items where order_id in (select id from purchase_orders where status='completed'); get diagnostics n=row_count; res:=res||' completed_PO_items_del='||n; exception when others then res:=res||' completed_PO='||sqlstate; end;
 begin delete from goods_receipt_items where receipt_id in (select id from goods_receipts where status='posted'); get diagnostics n=row_count; res:=res||' posted_GR_items_del='||n; exception when others then res:=res||' posted_GR='||sqlstate; end;
 begin delete from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b'; get diagnostics n=row_count; res:=res||' posted_journal_invoice_items_del='||n; exception when others then res:=res||' inv_posted='||sqlstate; end;
 begin update quote_items set quantity=quantity+1 where quote_id in (select id from quotes where status='converted'); get diagnostics n=row_count; res:=res||' converted_quote_items_upd='||n; exception when others then res:=res||' conv_quote='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id in (select id from invoices where status='approved'); get diagnostics n=row_count; res:=res||' approved_invoice_items_upd(allowed by decision)='||n; exception when others then res:=res||' approved_inv='||sqlstate; end;
 raise notice 'admin:%',res; end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"61f80fbb-3081-4a56-8a67-5c246efb2721","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare n int; res text:=''; begin
 begin delete from purchase_invoice_items where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; res:=res||' posted_PI_items_del='||n; exception when others then res:=res||' posted_PI_items_del='||sqlstate; end;
 begin delete from purchase_order_items where order_id in (select id from purchase_orders where status='completed'); get diagnostics n=row_count; res:=res||' completed_PO_items_del='||n; exception when others then res:=res||' completed_PO='||sqlstate; end;
 begin delete from goods_receipt_items where receipt_id in (select id from goods_receipts where status='posted'); get diagnostics n=row_count; res:=res||' posted_GR_items_del='||n; exception when others then res:=res||' posted_GR='||sqlstate; end;
 begin delete from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b'; get diagnostics n=row_count; res:=res||' posted_journal_invoice_items_del='||n; exception when others then res:=res||' inv_posted='||sqlstate; end;
 begin update quote_items set quantity=quantity+1 where quote_id in (select id from quotes where status='converted'); get diagnostics n=row_count; res:=res||' converted_quote_items_upd='||n; exception when others then res:=res||' conv_quote='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id in (select id from invoices where status='approved'); get diagnostics n=row_count; res:=res||' approved_invoice_items_upd(allowed by decision)='||n; exception when others then res:=res||' approved_inv='||sqlstate; end;
 raise notice 'accountant:%',res; end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"342bf2d6-cc17-4fec-b27f-e83c767912ea","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare n int; res text:=''; begin
 begin delete from purchase_invoice_items where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; res:=res||' posted_PI_items_del='||n; exception when others then res:=res||' posted_PI_items_del='||sqlstate; end;
 begin delete from purchase_order_items where order_id in (select id from purchase_orders where status='completed'); get diagnostics n=row_count; res:=res||' completed_PO_items_del='||n; exception when others then res:=res||' completed_PO='||sqlstate; end;
 begin delete from goods_receipt_items where receipt_id in (select id from goods_receipts where status='posted'); get diagnostics n=row_count; res:=res||' posted_GR_items_del='||n; exception when others then res:=res||' posted_GR='||sqlstate; end;
 begin delete from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b'; get diagnostics n=row_count; res:=res||' posted_journal_invoice_items_del='||n; exception when others then res:=res||' inv_posted='||sqlstate; end;
 begin update quote_items set quantity=quantity+1 where quote_id in (select id from quotes where status='converted'); get diagnostics n=row_count; res:=res||' converted_quote_items_upd='||n; exception when others then res:=res||' conv_quote='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id in (select id from invoices where status='approved'); get diagnostics n=row_count; res:=res||' approved_invoice_items_upd(allowed by decision)='||n; exception when others then res:=res||' approved_inv='||sqlstate; end;
 raise notice 'sales:%',res; end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"40d32370-ce7b-40f4-86f4-392690e549bf","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare n int; res text:=''; begin
 begin delete from purchase_invoice_items where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; res:=res||' posted_PI_items_del='||n; exception when others then res:=res||' posted_PI_items_del='||sqlstate; end;
 begin delete from purchase_order_items where order_id in (select id from purchase_orders where status='completed'); get diagnostics n=row_count; res:=res||' completed_PO_items_del='||n; exception when others then res:=res||' completed_PO='||sqlstate; end;
 begin delete from goods_receipt_items where receipt_id in (select id from goods_receipts where status='posted'); get diagnostics n=row_count; res:=res||' posted_GR_items_del='||n; exception when others then res:=res||' posted_GR='||sqlstate; end;
 begin delete from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b'; get diagnostics n=row_count; res:=res||' posted_journal_invoice_items_del='||n; exception when others then res:=res||' inv_posted='||sqlstate; end;
 begin update quote_items set quantity=quantity+1 where quote_id in (select id from quotes where status='converted'); get diagnostics n=row_count; res:=res||' converted_quote_items_upd='||n; exception when others then res:=res||' conv_quote='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id in (select id from invoices where status='approved'); get diagnostics n=row_count; res:=res||' approved_invoice_items_upd(allowed by decision)='||n; exception when others then res:=res||' approved_inv='||sqlstate; end;
 raise notice 'warehouse:%',res; end $$;
rollback;
