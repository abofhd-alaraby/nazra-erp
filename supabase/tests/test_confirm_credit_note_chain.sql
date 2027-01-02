-- test_confirm_credit_note_chain.sql
-- تلات حالات على confirm_credit_note بنداء حقيقي، جوّه معاملة بترجع لورا.
-- كل حالة بتتأكد بشرط وبترمي لو الشرط اتحل — مفيش notice بيمشي الاختبار.
-- أ) إشعار ببنود: حركة مخزون + قيد مخزون مرحّل ومتوازن.
-- ب) إشعار بلا بنود: success=true · stock.reason=no_items · صفر قيد مخزون.
-- ج) حركة المخزون مرفوضة: success=false · CONFIRM_FAILED · الإشعار يفضل draft · سطر فشل واحد.
--
-- التشغيل: psql -q -v ON_ERROR_STOP=1 -d <build> -f supabase/tests/test_confirm_credit_note_chain.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"service_role"}',true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; inv uuid; cn uuid; cn2 uuid; cn3 uuid;
  u uuid := 'b0000000-0000-0000-0000-0000000000c1';
  r jsonb; mv int; j int; jid uuid; bal_ok boolean; st text; lg int;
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

  -- ===== أ) إشعار ببنود =====
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-A',inv,c,100,'draft') returning id into cn;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn,p,1,100,100);
  r := public.confirm_credit_note(cn);

  if coalesce((r->>'success')::boolean,false) is not true then
    raise exception 'ASSERT أ: success مش true — %', r::text; end if;
  select status into st from public.credit_notes where id=cn;
  if st <> 'confirmed' then raise exception 'ASSERT أ: الحالة % مش confirmed', st; end if;
  select count(*) into mv from public.stock_movements where reference_type='credit_note' and reference_id=cn;
  if mv <> 1 then raise exception 'ASSERT أ: حركات المخزون % مش 1', mv; end if;
  select count(*) into j from public.journals where source_type='credit_note_inventory' and source_id=cn;
  if j <> 1 then raise exception 'ASSERT أ: قيود المخزون % مش 1', j; end if;
  select id into jid from public.journals where source_type='credit_note_inventory' and source_id=cn limit 1;
  if not (select is_posted from public.journals where id=jid) then
    raise exception 'ASSERT أ: قيد المخزون مش مرحّل'; end if;
  select (coalesce(sum(debit_amount),0) = coalesce(sum(credit_amount),0) and coalesce(sum(debit_amount),0) > 0)
    into bal_ok from public.journal_entries where journal_id=jid;
  if not coalesce(bal_ok,false) then
    raise exception 'ASSERT أ: قيد المخزون غير متوازن أو صفري'; end if;
  if (select count(*) from public.journal_entries where journal_id=jid) < 2 then
    raise exception 'ASSERT أ: قيد المخزون أقل من سطرين'; end if;

  -- ===== ب) إشعار بلا بنود =====
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-B',inv,c,50,'draft') returning id into cn2;
  r := public.confirm_credit_note(cn2);
  if coalesce((r->>'success')::boolean,false) is not true then
    raise exception 'ASSERT ب: success مش true — %', r::text; end if;
  if coalesce(r->'stock'->>'reason','') <> 'no_items' then
    raise exception 'ASSERT ب: stock.reason = % مش no_items', coalesce(r->'stock'->>'reason','<none>'); end if;
  if exists (select 1 from public.journals where source_type='credit_note_inventory' and source_id=cn2) then
    raise exception 'ASSERT ب: اتولد قيد مخزون لإشعار بلا بنود'; end if;

  -- ===== ج) فشل حركة المخزون =====
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'CC-C',inv,c,40,'draft') returning id into cn3;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn3,p,1,40,40);
  create or replace function public.tmp_block_mv() returns trigger language plpgsql as $t$
  begin raise exception 'MOVEMENT_BLOCKED_FOR_TEST'; end $t$;
  create trigger tmp_block_mv before insert on public.stock_movements for each row execute function public.tmp_block_mv();
  r := public.confirm_credit_note(cn3);
  drop trigger tmp_block_mv on public.stock_movements;
  drop function public.tmp_block_mv();

  if coalesce((r->>'success')::boolean,true) is not false then
    raise exception 'ASSERT ج: success مش false — %', r::text; end if;
  if coalesce(r->>'error','') <> 'CONFIRM_FAILED' then
    raise exception 'ASSERT ج: error = % مش CONFIRM_FAILED', coalesce(r->>'error','<none>'); end if;
  select status into st from public.credit_notes where id=cn3;
  if st <> 'draft' then raise exception 'ASSERT ج: الحالة % مش draft بعد الفشل', st; end if;
  select count(*) into lg from public.document_posting_log where document_id=cn3 and status='failed';
  if lg <> 1 then raise exception 'ASSERT ج: سطور الفشل % مش 1', lg; end if;

  raise notice 'PASS: أ) قيد مخزون مرحّل ومتوازن بسطرين · ب) بلا بنود skipped · ج) فشل CONFIRM_FAILED والحالة draft وسطر فشل واحد';
end $$;
rollback;
