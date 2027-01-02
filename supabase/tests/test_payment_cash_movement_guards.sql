-- test_payment_cash_movement_guards.sql
-- بيقيس التلاتة اللي في 20270102090000 بنداء حقيقي على مسار الدفع، جوّه معاملة بترجع لورا.
-- قبل الميجريشن: A حركات=0 وفرق الرصيد=0 · C وD بيتقبلوا.
-- بعد الميجريشن: A حركة واحدة وفرق الرصيد = المبلغ · B (تحويل بنكي) صفر · C وD مرفوضين.
-- التشغيل: psql -d <db> -f supabase/tests/test_payment_cash_movement_guards.sql
begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims','{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  c uuid; c2 uuid; p uuid; reg uuid; inv uuid; inv2 uuid; pay uuid; bal0 numeric; bal1 numeric; mv int; ok text;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  insert into public.customers(tenant_id,name) values (t,'عميل تاني') returning id into c2;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-PG',60,100) returning id into p; end if;
  select id into reg from public.cash_registers where tenant_id=t and is_active limit 1;
  if reg is null then insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance) values (t,'خزنة',true,1000,1000) returning id into reg; end if;

  -- A: دفعة نقدية على فاتورة معتمدة
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'PG-A',c,current_date,'draft','pending',200,200) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,2,100,200);
  perform public.approve_invoice_posted(inv);
  select current_balance into bal0 from public.cash_registers where id=reg;
  pay := (public.create_payment_posted(jsonb_build_object('invoice_id',inv,'customer_id',c,'amount',200,'payment_method','cash','payment_date',current_date,'cash_register_id',reg))->>'payment_id')::uuid;
  select current_balance into bal1 from public.cash_registers where id=reg;
  select count(*) into mv from public.cash_transactions where reference_type='payment' and reference_id=pay;
  raise notice 'A نقدي: حركات=% رصيد قبل=% بعد=% فرق=%', mv, bal0, bal1, coalesce(bal1,0)-coalesce(bal0,0);

  -- B: دفعة بنك
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'PG-B',c,current_date,'draft','pending',100,100) returning id into inv2;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv2,p,1,100,100);
  perform public.approve_invoice_posted(inv2);
  pay := (public.create_payment_posted(jsonb_build_object('invoice_id',inv2,'customer_id',c,'amount',100,'payment_method','bank_transfer','payment_date',current_date))->>'payment_id')::uuid;
  select count(*) into mv from public.cash_transactions where reference_type='payment' and reference_id=pay;
  raise notice 'B بنك: حركات=%', mv;

  -- C: دفعة على فاتورة مش معتمدة
  ok := 'اتقبلت (مفيش حارس)';
  begin
    insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
      values (t,'PG-C',c,current_date,'draft','pending',50,50) returning id into inv;
    insert into public.payments(tenant_id,invoice_id,customer_id,amount,payment_method,payment_date) values (t,inv,c,50,'cash',current_date);
  exception when others then ok := 'مرفوضة: '||SQLERRM;
  end;
  raise notice 'C فاتورة غير معتمدة: %', ok;

  -- D: دفعة بعميل مختلف
  ok := 'اتقبلت (مفيش حارس)';
  begin
    insert into public.payments(tenant_id,invoice_id,customer_id,amount,payment_method,payment_date) values (t,inv2,c2,10,'bank_transfer',current_date);
  exception when others then ok := 'مرفوضة: '||SQLERRM;
  end;
  raise notice 'D عميل مختلف: %', ok;
end $$;
rollback;
