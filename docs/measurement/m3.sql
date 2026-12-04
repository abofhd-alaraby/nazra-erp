select now() at time zone 'Africa/Cairo' t;
begin;
\if :apply
\i ./supabase/migrations/20261204400000_guard_private_state_functions.sql
\endif
create temp table pi as select id from purchase_invoices where tenant_id='a0000000-0000-0000-0000-000000000001' and status='posted' limit 1;
create temp table fi as select id from invoices where id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
create temp table ci as select id from invoices where id='3d1f43d3-f9c8-4630-98cf-008f47e6f924';
-- parent in other company B (posted), cloned from template
insert into purchase_invoices select (jsonb_populate_record(null::purchase_invoices, to_jsonb(p)||jsonb_build_object('id',gen_random_uuid(),'tenant_id','b5e4cdad-474d-45a9-a1ff-16162da5a093','invoice_number','OTHER-'||substr(md5(random()::text),1,5),'status','posted'))).* from purchase_invoices p where p.id=(select id from pi);
create temp table bpi as select id from purchase_invoices where tenant_id='b5e4cdad-474d-45a9-a1ff-16162da5a093' and invoice_number like 'OTHER-%' limit 1;
create temp table pitem as select id from purchase_invoice_items where invoice_id=(select id from pi) limit 1;
grant select on pi,fi,ci,bpi,pitem to authenticated,service_role;
create or replace function pg_temp.t(who text, uid text) returns void language plpgsql as $$ begin null; end $$;
\set role_a authenticated
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare r text:=''; n int; tpl record; begin
 begin delete from purchase_invoice_items where id=(select id from pitem); get diagnostics n=row_count; r:=r||' admin_del_posted_PI_item='||n; exception when others then r:=r||' admin_del_posted_PI_item='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id=(select id from fi); get diagnostics n=row_count; r:=r||' admin_upd_posted_inv_item='||n; exception when others then r:=r||' admin_upd_posted_inv_item='||sqlstate; end;
 begin update invoice_items set quantity=quantity where invoice_id=(select id from ci); get diagnostics n=row_count; r:=r||' ctrl_admin_approved='||n; exception when others then r:=r||' ctrl_admin_approved='||sqlstate; end;
 raise notice 'AUTH:%', r; end $$;
reset role;
select set_config('request.jwt.claims','{"role":"service_role"}',true) \gset y
set local role service_role;
do $$ declare r text:=''; n int; begin
 begin delete from purchase_invoice_items where id=(select id from pitem); get diagnostics n=row_count; r:=r||' svc_del_posted_PI_item='||n; exception when others then r:=r||' svc_del_posted_PI_item='||sqlstate; end;
 begin update invoice_items set quantity=quantity+1 where invoice_id=(select id from fi); get diagnostics n=row_count; r:=r||' svc_upd_posted_inv_item='||n; exception when others then r:=r||' svc_upd_posted_inv_item='||sqlstate; end;
 begin update invoice_items set quantity=quantity where invoice_id=(select id from ci); get diagnostics n=row_count; r:=r||' ctrl_svc_approved='||n; exception when others then r:=r||' ctrl_svc_approved='||sqlstate; end;
 begin insert into purchase_invoice_items (invoice_id, tenant_id, product_id, quantity, unit_price, total_price) select (select id from bpi), 'a0000000-0000-0000-0000-000000000001', product_id, 1, 1, 1 from purchase_invoice_items where id=(select id from pitem); get diagnostics n=row_count; r:=r||' svc_insert_A_child_under_B_posted='||n; exception when others then r:=r||' svc_insert_A_child_under_B_posted='||sqlstate; end;
 raise notice 'SVC:%', r; end $$;
reset role;
rollback;
