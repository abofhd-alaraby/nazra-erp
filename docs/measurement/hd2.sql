-- Placeholders. Substitute real identifiers from your own environment before running.
select now() at time zone 'Africa/Cairo' t;
begin;
select set_config('request.jwt.claims','{"sub":"{{USER_SALES_ID}}","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare c uuid; p uuid; i uuid; q uuid; r record; j0 int; pay0 int; j1 int; pay1 int; begin
 select id into c from customers where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
 select id into p from products where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1;
 select count(*) into j0 from journals; select count(*) into pay0 from payments;
 begin
  i := save_invoice_with_items(null, jsonb_build_object('customer_id',c,'status','completed','payment_status','paid','total_amount',5000,'paid_amount',5000,'subtotal',5000,'created_by','{{USER_ADMIN_ID}}','invoice_number','HDR-TEST-1'), jsonb_build_array(jsonb_build_object('product_id',p,'quantity',1,'unit_price',5000,'total_price',5000)));
  select status, payment_status, paid_amount, total_amount, created_by into r from invoices where id=i;
  raise notice 'INVOICE saved: status=% pay=% paid=% total=% created_by=%', r.status,r.payment_status,r.paid_amount,r.total_amount,r.created_by;
  raise notice 'INVOICE has journal=%  has payment row=%', (select count(*) from journals where source_id=i), (select count(*) from payments where invoice_id=i);
 exception when others then raise notice 'INVOICE ERR % %', sqlstate, sqlerrm; end;
 begin
  q := save_quotation_with_items(null, jsonb_build_object('customer_id',c,'valid_until','2027-01-01','status','converted','total_amount',7777,'subtotal',7777,'created_by','{{USER_ADMIN_ID}}'), jsonb_build_array(jsonb_build_object('product_id',p,'quantity',1,'unit_price',7777,'total_price',7777)));
  select status, total_amount, created_by into r from quotes where id=q;
  raise notice 'QUOTE saved: status=% total=% created_by=% (sales uid is {{USER_SALES_ID}})', r.status,r.total_amount,r.created_by;
 exception when others then raise notice 'QUOTE ERR % %', sqlstate, sqlerrm; end;
 select count(*) into j1 from journals; select count(*) into pay1 from payments;
 raise notice 'journals % -> %, payments % -> %', j0,j1,pay0,pay1;
end $$;
rollback;
