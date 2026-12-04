select now() at time zone 'Africa/Cairo' t;
create table _atest as select * from purchase_invoices where id='2860f261-a9b4-4922-b5f8-1e017cbd11e8';
update _atest set id=gen_random_uuid(), status='draft', purchase_order_id=null, invoice_number='ATOM-TEST';
insert into purchase_invoices select * from _atest;
insert into purchase_invoice_items select (jsonb_populate_record(null::purchase_invoice_items, to_jsonb(i)||jsonb_build_object('id',gen_random_uuid(),'invoice_id',(select id from _atest)))).* from purchase_invoice_items i where i.invoice_id='2860f261-a9b4-4922-b5f8-1e017cbd11e8' limit 1;
select id::text sid from _atest \gset
select set_config('request.jwt.claims','{"sub":"40d32370-ce7b-40f4-86f4-392690e549bf","role":"authenticated"}',false) \gset x
set role authenticated;
select set_config('my.sid',:'sid',false) \gset z
do $$ begin begin perform post_purchase_invoice(current_setting('my.sid')::uuid); exception when others then raise notice 'CALL FAILED: %', sqlerrm; end; end $$;
reset role;
select 'after_commit' k, p.status, p.posted_at, (select count(*) from journals j where j.source_type='purchase_invoice' and j.source_id=p.id) journals from purchase_invoices p where id=:'sid'::uuid;
delete from purchase_invoice_items where invoice_id=:'sid'::uuid;
delete from purchase_invoices where id=:'sid'::uuid;
drop table _atest;
select 'cleanup' k,(select count(*) from purchase_invoices where invoice_number='ATOM-TEST') left_rows;
