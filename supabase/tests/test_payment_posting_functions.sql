-- اختبار انحدار: دوال ترحيل الدفعة موجودة وبتشتغل، مش بس موجودة بالاسم.
--
-- العيب اللي بيقفله: create_payment_posted و_payment_row_and_journal و_assert_cash_register
-- موجودين على المنشورة ومش في المستودع، وprocess-payment بينادي الأولى. أي قاعدة
-- مبنية من المستودع كانت كل دفعة فيها بتفشل: function does not exist.
--
-- قبل الميجريشن: النداء بيرمي «function ... does not exist» فالاختبار بيفشل.
-- بعدها: بيرجّع صف دفعة وقيد بسطرين.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_payment_posting_functions.sql

begin;

-- log_activity()/guard_tenant_write() بيحوّلوا current_setting لـjson، والاتصال المباشر
-- بيسيب القيم فاضية فالتحويل بيرمي. الاختبار مش بيقيس العيب ده.
select set_config('request.headers', '{}', true);
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);

do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; reg uuid; inv uuid; r jsonb; pay uuid; j uuid; n int;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-P',60,100) returning id into p; end if;
  select id into reg from public.cash_registers where tenant_id=t and is_active limit 1;
  if reg is null then insert into public.cash_registers(tenant_id,name,is_active,current_balance,opening_balance) values (t,'خزنة',true,1000,1000) returning id into reg; end if;
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'E2E-INV',c,current_date,'draft','pending',200,200) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,2,100,200);
  perform public.approve_invoice_posted(inv);
  raise notice 'P1 الفاتورة معتمدة: %', (select approval_status from public.invoices where id=inv);
  r := public.create_payment_posted(jsonb_build_object(
        'invoice_id', inv, 'customer_id', c, 'amount', 100, 'payment_method', 'cash',
        'payment_date', current_date, 'cash_register_id', reg, 'reference_number','E2E-1','notes','اختبار'));
  raise notice 'P2 create_payment_posted: %', left(r::text,200);
  pay := (r->>'payment_id')::uuid; j := (r->>'journal_id')::uuid;
  raise notice 'P3 صف الدفعة موجود: % · القيد موجود: % · سطور القيد: %',
    exists(select 1 from public.payments where id=pay),
    exists(select 1 from public.journals where id=j),
    (select count(*) from public.journal_entries where journal_id=j);

  if not exists(select 1 from public.payments where id=pay) then
    raise exception 'ASSERTION FAILED: مفيش صف دفعة بالمعرّف %', pay;
  end if;
  if not exists(select 1 from public.journals where id=j) then
    raise exception 'ASSERTION FAILED: مفيش قيد بالمعرّف %', j;
  end if;
  if (select count(*) from public.journal_entries where journal_id=j) < 2 then
    raise exception 'ASSERTION FAILED: القيد % أقل من سطرين', j;
  end if;
  raise notice 'PASS: create_payment_posted رجّعت صف دفعة % وقيد % بسطرين', pay, j;  
end $$;


rollback;
