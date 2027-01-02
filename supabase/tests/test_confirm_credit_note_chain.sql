-- test_confirm_credit_note_chain.sql
-- تلات حالات على confirm_credit_note بنداء حقيقي، جوّه معاملة بترجع لورا.
-- أ) إشعار ببنود: قبل الحزمة قيود المخزون = 0 (الحركة موجودة والقيد مش بيتعمل). بعدها = 1 ومتوازن.
-- ب) إشعار بلا بنود: بعد الحزمة success=true وstock.reason=no_items.
-- ج) حركة المخزون مرفوضة بتريجر مؤقت: success=false · CONFIRM_FAILED · الإشعار يفضل draft ·
--    سطر فشل في document_posting_log = 1. (الحالة دي مقاسة قبل وبعد ومفيش فرق — حارس مش إصلاح.)
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"service_role"}',true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; inv uuid; cn uuid; cn2 uuid;
  u uuid := 'b0000000-0000-0000-0000-0000000000c1';
  r jsonb; mv int; j int; bal text; st text; lg int;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-CC',60,100) returning id into p; end if;
  insert into auth.users(id,email,email_confirmed_at) values (u,'cc@x.test',now()) on conflict (id) do nothing;
  insert into public.profiles(id,full_name,is_active) values (u,'مستخدم',true) on conflict (id) do update set is_active=true;
  insert into public.user_tenants(user_id,tenant_id,role,is_default) values (u,t,'owner',true) on conflict do nothing;
  insert into public.user_roles(user_id,tenant_id,role) values (u,t,'admin') on conflict do nothing;
  perform set_config('request.jwt.claim.sub',u::text,true);
  perform set_config('request.jwt.claims',json_build_object('sub',u,'role','authenticated')::text,true);

  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'CC-INV',c,current_date,'draft','pending',500,500) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,5,100,500);
  perform public.approve_invoice_posted(inv);

  -- أ) إشعار ببنود
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-A',inv,c,100,'draft') returning id into cn;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn,p,1,100,100);
  r := public.confirm_credit_note(cn);
  select status into st from public.credit_notes where id=cn;
  select count(*) into mv from public.stock_movements where reference_type='credit_note' and reference_id=cn;
  select count(*) into j from public.journals where source_type='credit_note_inventory' and source_id=cn;
  raise notice 'أ) بنود: success=% · الحالة=% · حركات=% · قيود مخزون=%', r->>'success', st, mv, j;
  raise notice '   متوازن؟ %', coalesce((select (sum(debit_amount)=sum(credit_amount))::text from public.journal_entries where journal_id=(select id from public.journals where source_type='credit_note_inventory' and source_id=cn limit 1)),'<مفيش>');

  -- ب) إشعار بلا بنود (تسوية مالية)
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-B',inv,c,50,'draft') returning id into cn2;
  r := public.confirm_credit_note(cn2);
  select status into st from public.credit_notes where id=cn2;
  raise notice 'ب) بلا بنود: success=% · الحالة=% · stock=%', r->>'success', st, coalesce(r->'stock'->>'reason','-');

  -- ج) فشل الحركة: تريجر مؤقت بيرفض الكتابة في stock_movements
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-C',inv,c,40,'draft') returning id into cn;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn,p,1,40,40);
  create or replace function public.tmp_block_mv() returns trigger language plpgsql as $t$
  begin raise exception 'MOVEMENT_BLOCKED_FOR_TEST'; end $t$;
  create trigger tmp_block_mv before insert on public.stock_movements for each row execute function public.tmp_block_mv();
  r := public.confirm_credit_note(cn);
  select status into st from public.credit_notes where id=cn;
  select count(*) into lg from public.document_posting_log where document_id=cn and status='failed';
  raise notice 'ج) فشل: success=% · error=% · الحالة=% · سطر فشل=%', r->>'success', r->>'error', st, lg;
  drop trigger tmp_block_mv on public.stock_movements;
  drop function public.tmp_block_mv();
end $$;
rollback;
