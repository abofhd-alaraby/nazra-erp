begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims', json_build_object('sub', coalesce((select user_id::text from public.user_tenants where tenant_id='a0000000-0000-0000-0000-000000000001' limit 1),'11111111-1111-1111-1111-111111111111'),'role','authenticated')::text, true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  cust uuid; prod uuid; reg uuid; per uuid; jd date; inv uuid; res jsonb;
begin
  select id into cust from public.customers where tenant_id=t limit 1;
  if cust is null then insert into public.customers (tenant_id,name) values (t,'ع') returning id into cust; end if;
  select id into prod from public.products where tenant_id=t limit 1;
  if prod is null then insert into public.products (tenant_id,name) values (t,'م') returning id into prod; end if;
  select id, start_date into per, jd from public.fiscal_periods where tenant_id=t order by (start_date<=current_date and end_date>=current_date) desc, start_date desc limit 1;
  jd := least(greatest(jd, current_date-1), (select end_date from public.fiscal_periods where id=per));
  update public.cash_registers set is_active=false where tenant_id=t;
  insert into public.cash_registers (tenant_id,name,is_active) values (t,'خزنة التكافؤ',true) returning id into reg;

  insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method, total_amount, paid_amount, invoice_date)
  values (t,'PARITY-1', cust,'draft','pending','credit',1000,0,jd) returning id into inv;
  insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id) values (inv, prod, 1, 1000, 1000, t);
  update public.invoices set status='approved', approval_status='approved' where id=inv;
  perform public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',100,'payment_method','bank_transfer','payment_date',jd));

  -- ١) trim
  begin
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',10,'payment_method',' cash ','payment_date',jd,'cash_register_id',reg));
    raise notice 'PARITY trim: ACCEPTED ('' cash '' => cash)';
  exception when others then raise notice 'PARITY trim: REFUSED % — %', sqlstate, sqlerrm;
  end;

  -- ٢) مبلغ موجب
  begin
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',0,'payment_method','cash','payment_date',jd,'cash_register_id',reg));
    raise notice 'PARITY amount=0: ACCEPTED (unexpected)';
  exception when others then raise notice 'PARITY amount=0: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;
  begin
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',-5,'payment_method','cash','payment_date',jd,'cash_register_id',reg));
    raise notice 'PARITY amount=-5: ACCEPTED (unexpected)';
  exception when others then raise notice 'PARITY amount=-5: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;

  -- ٣) سماحية السنت: المتبقي = 890 بعد دفعة ١٠٠ + ١٠
  begin
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv,'amount',890.01,'payment_method','bank_transfer','payment_date',jd));
    raise notice 'PARITY due+0.01: ACCEPTED';
  exception when others then raise notice 'PARITY due+0.01: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;
  declare inv2 uuid;
  begin
    insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method, total_amount, paid_amount, invoice_date)
    values (t,'PARITY-2', cust,'draft','pending','credit',1000,0,jd) returning id into inv2;
    insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id) values (inv2, prod, 1, 1000, 1000, t);
    update public.invoices set status='approved', approval_status='approved' where id=inv2;
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv2,'amount',1000.01,'payment_method','bank_transfer','payment_date',jd));
    raise notice 'PARITY due+0.01 fresh invoice: ACCEPTED';
  exception when others then raise notice 'PARITY due+0.01 fresh invoice: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;
  declare inv3 uuid;
  begin
    insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method, total_amount, paid_amount, invoice_date)
    values (t,'PARITY-3', cust,'draft','pending','credit',1000,0,jd) returning id into inv3;
    insert into public.invoice_items (invoice_id, product_id, quantity, unit_price, total_price, tenant_id) values (inv3, prod, 1, 1000, 1000, t);
    update public.invoices set status='approved', approval_status='approved' where id=inv3;
    res := public.create_payment_posted(jsonb_build_object('invoice_id',inv3,'amount',1000.02,'payment_method','bank_transfer','payment_date',jd));
    raise notice 'PARITY due+0.02 fresh invoice: ACCEPTED (unexpected)';
  exception when others then raise notice 'PARITY due+0.02 fresh invoice: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;

  -- ٤) فاتورة إلزامية
  begin
    res := public.create_payment_posted(jsonb_build_object('amount',10,'payment_method','cash','payment_date',jd,'cash_register_id',reg));
    raise notice 'PARITY no-invoice: ACCEPTED (unexpected)';
  exception when others then raise notice 'PARITY no-invoice: REFUSED % — %', sqlstate, split_part(sqlerrm,'—',1);
  end;
end $$;
rollback;
