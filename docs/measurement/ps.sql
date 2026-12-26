-- Placeholders. Substitute real identifiers from your own environment before running.
select now() at time zone 'Africa/Cairo' t;
begin;
\if :fix
\i ./supabase/migrations/20261204380000_parent_doc_status_scoped.sql
\endif
create temp table x as select id from purchase_invoices where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
insert into purchase_invoices select (jsonb_populate_record(null::purchase_invoices, to_jsonb(p)||jsonb_build_object('id',gen_random_uuid(),'tenant_id','{{TENANT_B}}','invoice_number','OTHER-TENANT-'||substr(md5(random()::text),1,5),'status','posted'))).* from purchase_invoices p where p.tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
create temp table y as select id from purchase_invoices where tenant_id='{{TENANT_B}}' limit 1;
grant select on x,y to authenticated;
select set_config('request.jwt.claims','{"sub":"{{USER_ADMIN_ID}}","role":"authenticated"}',true) \gset x
set local role authenticated;
select 'own_tenant_doc' k, _parent_doc_status('purchase_invoices',(select id from x)) s;
select 'OTHER_tenant_doc' k, _parent_doc_status('purchase_invoices',(select id from y)) s;
select 'other_table_leave_requests' k, _parent_doc_status('leave_requests',(select id from leave_requests limit 1)) s;
select 'non_status_table_profiles' k, (select case when true then 'n/a' end);
do $$ begin begin perform _parent_doc_status('profiles', gen_random_uuid()); raise notice 'profiles: no error'; exception when others then raise notice 'profiles: %', sqlstate; end; end $$;
reset role;
rollback;
