begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims', json_build_object('sub', coalesce((select user_id::text from public.user_tenants where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1),'11111111-1111-1111-1111-111111111111'),'role','authenticated')::text, true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  cust uuid; prod uuid; reg uuid; per uuid; jd date; inv uuid; res jsonb; v text;
begin
  select id into cust from public.customers where tenant_id=t limit 1;
  if cust is null then insert into public.customers (tenant_id,name) values (t,'ع') returning id into cust; end if;
  select id into prod from public.products where tenant_id=t limit 1;
  if prod is null then insert into public.products (tenant_id,name) values (t,'م') returning id into prod; end if;
  select id, start_date into per, jd from public.fiscal_periods where tenant_id=t order by (start_date<=current_date and end_date>=current_date) desc, start_date desc limit 1;
  jd := least(greatest(jd, current_date-1), (select end_date from public.fiscal_periods where id=per));
  update public.cash_registers set is_active=false where tenant_id=t;
  insert into public.cash_registers (tenant_id,name,is_active) values (t,'خزنة المسافات',true) returning id into reg;
  insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method, total_amount, paid_amount, invoice_date)
  values (t,'WS-1', cust,'draft','pending','credit',1000,0,jd) returning id into inv;
  insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id) values (inv, prod, 1, 1000, 1000, t);
  update public.invoices set status='approved', approval_status='approved' where id=inv;

  foreach v in array array['', ' ', E'\t\n', E'\u00A0', ' cash '] loop
    begin
      res := public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',1,'payment_method',v,'payment_date',jd,'cash_register_id',reg));
      raise notice 'DB input=<<%>> => ACCEPTED', replace(replace(v,E'\t','\\t'),E'\n','\\n');
    exception when others then
      raise notice 'DB input=<<%>> => % — %', replace(replace(replace(v,E'\t','\\t'),E'\n','\\n'),E'\u00A0','<NBSP>'), sqlstate, sqlerrm;
    end;
  end loop;
end $$;
rollback;
