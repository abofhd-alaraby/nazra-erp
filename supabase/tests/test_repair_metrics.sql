-- test_repair_metrics.sql
-- نداء حقيقي على repair_metrics() جوّه معاملة بترجع لورا.
-- المتوقع: ٩ مقاييس للمستأجر · gl_cash = مجموع الحسابات 1110/1120 · trial_debit = trial_credit.
-- التشغيل: psql -d <db> -f supabase/tests/test_repair_metrics.sql
begin;
select set_config('request.headers','{}',true);
select set_config('request.jwt.claims','{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; reg uuid; inv uuid; n int;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-RM',60,100) returning id into p; end if;
  select id into reg from public.cash_registers where tenant_id=t and is_active limit 1;
  if reg is null then insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance) values (t,'خزنة',true,1000,1000) returning id into reg; end if;
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'RM-1',c,current_date,'draft','pending',300,300) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,3,100,300);
  perform public.approve_invoice_posted(inv);
  perform public.create_payment_posted(jsonb_build_object('invoice_id',inv,'customer_id',c,'amount',300,'payment_method','cash','payment_date',current_date,'cash_register_id',reg));
  select count(*) into n from public.repair_metrics() where repair_metrics.tenant_id=t;
  raise notice 'عدد المقاييس للمستأجر: %', n;
  raise notice 'القيم: %', (select string_agg(metric||'='||value, ' · ' order by metric) from public.repair_metrics() where repair_metrics.tenant_id=t);
  raise notice 'gl_cash من الدالة = % | مجموع الحسابات 1110/1120 مباشرة = %',
    (select value from public.repair_metrics() where metric='gl_cash' and repair_metrics.tenant_id=t),
    (select round(sum(coalesce(e.debit_amount,0)-coalesce(e.credit_amount,0)),2) from public.chart_of_accounts a left join public.journal_entries e on e.account_id=a.id where a.tenant_id=t and a.code in ('1110','1120'));
  raise notice 'trial_debit=% trial_credit=%',
    (select value from public.repair_metrics() where metric='trial_debit' and repair_metrics.tenant_id=t),
    (select value from public.repair_metrics() where metric='trial_credit' and repair_metrics.tenant_id=t);
end $$;
rollback;
