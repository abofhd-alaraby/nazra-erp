-- Placeholders. Substitute real identifiers from your own environment before running.
begin;
\i ./supabase/migrations/20261204380000_parent_doc_status_scoped.sql
select set_config('request.jwt.claims','{"sub":"{{USER_ADMIN_ID}}","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare n int; r text:=''; begin
 begin delete from purchase_invoice_items where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; r:=r||' posted_PI_items_del='||n; exception when others then r:=r||' posted_PI_items_del='||sqlstate; end;
 begin delete from invoice_items where invoice_id='{{INVOICE_POSTED_ID}}'; get diagnostics n=row_count; r:=r||' posted_inv_items_del='||n; exception when others then r:=r||' posted_inv_items_del='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id='{{INVOICE_APPROVED_ID}}'; get diagnostics n=row_count; r:=r||' approved_inv_items_upd='||n; exception when others then r:=r||' approved_inv='||sqlstate; end;
 raise notice 'REGRESSION:%',r; end $$;
rollback;
