-- test_credit_note_inventory_journal.sql
-- تأكيد إشعار دائن بلا قيد مخزون قبل الحزمة، وبقيد متوازن بعدها.
-- قبل الميجريشن: journals بـsource_type='credit_note_inventory' = 0 بعد التأكيد.
-- بعد الميجريشن: 1، ومتوازن (مدين = دائن).
-- ملاحظة: الدالة بتجمع stock_movements بالمرجع ('credit_note', credit_note_id) — فلو مفيش
-- حركة مخزون للإشعار، القيد بيتخطّى بصمت (return null). الحركة نفسها بتتكتب من مسار تاني.
-- التشغيل: psql -d <db> -f supabase/tests/test_credit_note_inventory_journal.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"service_role"}',true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; inv uuid; cn uuid; n int; j int;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-CN',60,100) returning id into p; end if;
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'CN-INV',c,current_date,'draft','pending',300,300) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,3,100,300);
  -- الاعتماد محتاج هوية مستخدم: نجهّز عضو أدمن في نفس الشركة
  insert into auth.users(id,email,email_confirmed_at) values ('b0000000-0000-0000-0000-0000000000c1','cn@x.test',now()) on conflict (id) do nothing;
  insert into public.profiles(id,full_name,is_active) values ('b0000000-0000-0000-0000-0000000000c1','مستخدم',true) on conflict (id) do update set is_active=true;
  insert into public.user_tenants(user_id,tenant_id,role,is_default) values ('b0000000-0000-0000-0000-0000000000c1',t,'owner',true) on conflict do nothing;
  insert into public.user_roles(user_id,tenant_id,role) values ('b0000000-0000-0000-0000-0000000000c1',t,'admin') on conflict do nothing;
  perform set_config('request.jwt.claim.sub','b0000000-0000-0000-0000-0000000000c1',true);
  perform set_config('request.jwt.claims','{"sub":"b0000000-0000-0000-0000-0000000000c1","role":"authenticated"}',true);
  perform public.approve_invoice_posted(inv);
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  insert into public.stock_movements(tenant_id,product_id,movement_type,quantity,reference_type,reference_id)
    values (t,p,'out',3,'invoice',inv);
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CN-T1',inv,c,100,'draft') returning id into cn;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn,p,1,100,100);
  -- الدالة بتجمع حركات المخزون المرجعها 'credit_note' على الإشعار نفسه
  insert into public.stock_movements(tenant_id,product_id,movement_type,quantity,reference_type,reference_id)
    values (t,p,'in',1,'credit_note',cn);
  select count(*) into n from public.journals where source_type='credit_note_inventory' and source_id=cn;
  raise notice 'قبل التأكيد: قيود مخزون = %', n;
  update public.credit_notes set status='confirmed' where id=cn;
  select count(*) into j from public.journals where source_type='credit_note_inventory' and source_id=cn;
  raise notice 'بعد التأكيد: قيود مخزون = %', j;
  raise notice 'قيد متوازن؟ %', coalesce((select (sum(debit_amount)=sum(credit_amount))::text from public.journal_entries where journal_id=(select id from public.journals where source_type='credit_note_inventory' and source_id=cn limit 1)),'<مفيش قيد>');
end $$;
rollback;
