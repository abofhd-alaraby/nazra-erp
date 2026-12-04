begin;
select set_config('request.jwt.claims','{"role":"service_role"}',true) \gset x
set local role service_role;
do $$ declare n int; r text:=''; begin
 begin delete from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b'; get diagnostics n=row_count; r:=r||' del_posted_inv='||n; exception when others then r:=r||' del_posted_inv='||sqlstate||':'||sqlerrm; end;
 begin update purchase_invoice_items set quantity=quantity+1 where invoice_id in (select id from purchase_invoices where status='posted'); get diagnostics n=row_count; r:=r||' upd_posted_PI='||n; exception when others then r:=r||' upd_posted_PI='||sqlstate||':'||sqlerrm; end;
 begin update invoice_items set quantity=quantity where invoice_id='3d1f43d3-f9c8-4630-98cf-008f47e6f924'; get diagnostics n=row_count; r:=r||' ctrl_approved='||n; exception when others then r:=r||' ctrl_approved='||sqlstate||':'||sqlerrm; end;
 raise notice 'SERVICE_ROLE:%',r; end $$;
rollback;
