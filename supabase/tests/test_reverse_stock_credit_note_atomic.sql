-- test_reverse_stock_credit_note_atomic.sql
-- حركة المخزون مرفوضة بتريجر مؤقت، والقياس على product_stock نفسه.
-- نسخة المستودع (قبل): بترجع success=true · product_stock +1 · حركة 0 — كمية اتحركت بلا أثر.
-- نسخة المنشورة (بعد): الاستثناء بيطلع · product_stock +0 · حركة 0 — الكمية والحركة مع بعض أو ولا حاجة.
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"service_role"}',true);
do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001'; c uuid; p uuid; inv uuid; cn uuid; w uuid;
  q0 numeric; q1 numeric; mv int; r jsonb; v text;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  if c is null then insert into public.customers(tenant_id,name) values (t,'عميل') returning id into c; end if;
  select id into p from public.products where tenant_id=t limit 1;
  if p is null then insert into public.products(tenant_id,name,sku,cost_price,selling_price) values (t,'منتج','SKU-RS',60,100) returning id into p; end if;
  select id into w from public.warehouses where tenant_id=t and is_active limit 1;
  if w is null then insert into public.warehouses(tenant_id,name,is_active) values (t,'مخزن',true) returning id into w; end if;
  insert into public.invoices(tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,total_amount,subtotal)
    values (t,'RS-INV',c,current_date,'draft','pending',300,300) returning id into inv;
  insert into public.invoice_items(tenant_id,invoice_id,product_id,quantity,unit_price,total_price) values (t,inv,p,3,100,300);
  insert into public.credit_notes(tenant_id,credit_note_number,invoice_id,customer_id,amount,status)
    values (t,'RS-CN',inv,c,100,'draft') returning id into cn;
  insert into public.credit_note_items(tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
    values (t,cn,p,1,100,100);

  select coalesce(sum(quantity),0) into q0 from public.product_stock where product_id=p;
  create or replace function public.tmp_block_mv2() returns trigger language plpgsql as $t$
  begin raise exception 'MOVEMENT_BLOCKED_FOR_TEST'; end $t$;
  create trigger tmp_block_mv2 before insert on public.stock_movements for each row execute function public.tmp_block_mv2();

  begin
    r := public.reverse_stock_for_credit_note(cn);
    v := 'رجعت: '||r::text;
  exception when others then
    v := 'رُميت: '||SQLERRM;
  end;
  select coalesce(sum(quantity),0) into q1 from public.product_stock where product_id=p;
  select count(*) into mv from public.stock_movements where reference_type='credit_note' and reference_id=cn;
  raise notice 'النتيجة: %', left(v,90);
  raise notice 'product_stock: قبل=% بعد=% فرق=% · حركات=%', q0, q1, q1-q0, mv;
  drop trigger tmp_block_mv2 on public.stock_movements;
  drop function public.tmp_block_mv2();
end $$;
rollback;
