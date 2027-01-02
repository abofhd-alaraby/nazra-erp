-- اختبار انحدار: خصم مخزون إذن التسليم لازم يقرأ الرصيد الحقيقي ويخصم منه،
-- ويرفض صراحةً لو الرصيد مش كفاية.
--
-- العيب اللي الاختبار ده بيقفله: apply_dn_stock_on_post كانت بتكتب
--   INSERT INTO product_stock (..., quantity = -delivered_qty)
--   ON CONFLICT (...) DO UPDATE ...
-- وتريجر nz_stock_guard (BEFORE INSERT OR UPDATE) بيرفض أي كمية سالبة،
-- وبيتفحص قبل ما ON CONFLICT يحوّل الإدخال لتحديث. فكل إذن تسليم كان بيفشل
-- بـSTOCK_NEGATIVE «المتاح 0» حتى لما الصف موجود ورصيده ٥.
--
-- على التعريف القديم: الحالة الأولى بتفشل بـSTOCK_NEGATIVE.
-- بعد الإصلاح: الحالة الأولى بتنجح والرصيد بيبقى ٣، والحالة التانية بترفض
-- بـSTOCK_NOT_AVAILABLE وما بتغيّرش رصيد ولا تسجّل حركة.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_delivery_note_stock.sql

begin;

-- log_activity() بيحوّل current_setting('request.headers', true) لـjson، والاتصال
-- المباشر بيسيبها سلسلة فاضية فالتحويل بيرمي. الاختبار مش بيقيس العيب ده.
select set_config('request.headers', '{}', true);

do $$
declare
  v_tenant uuid := '00000000-0000-4000-8000-00000000d001';
  v_user uuid := '00000000-0000-4000-8000-00000000d002';
  v_wh uuid;
  v_prod uuid;
  v_prod_empty uuid;
  v_cust uuid;
  v_dn uuid;
  v_dn_empty uuid;
  v_qty numeric;
  v_moves int;
  v_failed boolean := false;
begin
  insert into public.tenants(id, name, slug)
  values (v_tenant, 'اختبار خصم إذن التسليم', 'test-dn-stock');

  insert into auth.users(id, email, email_confirmed_at)
  values (v_user, 'dn-stock@example.test', now()) on conflict (id) do nothing;
  insert into public.profiles(id) values (v_user) on conflict (id) do nothing;
  insert into public.user_tenants(user_id, tenant_id, is_default) values (v_user, v_tenant, true);
  insert into public.user_roles(user_id, role, tenant_id) values (v_user, 'admin', v_tenant);

  insert into public.warehouses(tenant_id, name) values (v_tenant, 'مخزن اختبار') returning id into v_wh;
  insert into public.products(tenant_id, name, sku, cost_price, selling_price)
    values (v_tenant, 'منتج له رصيد', 'DN-STOCK-A', 60, 100) returning id into v_prod;
  insert into public.products(tenant_id, name, sku, cost_price, selling_price)
    values (v_tenant, 'منتج بلا رصيد', 'DN-STOCK-B', 60, 100) returning id into v_prod_empty;
  insert into public.customers(tenant_id, name) values (v_tenant, 'عميل اختبار') returning id into v_cust;

  -- الرصيد بيتكتب مباشرة: الاختبار بيقيس الخصم، مش الاستلام.
  insert into public.product_stock(tenant_id, product_id, warehouse_id, quantity)
    values (v_tenant, v_prod, v_wh, 5);
  insert into public.product_stock(tenant_id, product_id, warehouse_id, quantity)
    values (v_tenant, v_prod_empty, v_wh, 0);

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

  -- الحالة ١: رصيد ٥، صرف ٢ — لازم ينجح ويبقى ٣
  insert into public.delivery_notes(tenant_id, delivery_number, customer_id, delivery_date, status, warehouse_id)
    values (v_tenant, 'TEST-DN-A', v_cust, current_date, 'draft', v_wh) returning id into v_dn;
  insert into public.delivery_note_items(tenant_id, delivery_id, product_id, ordered_qty, delivered_qty)
    values (v_tenant, v_dn, v_prod, 2, 2);

  update public.delivery_notes set status = 'delivered' where id = v_dn;

  select quantity into v_qty from public.product_stock
   where product_id = v_prod and warehouse_id = v_wh;
  if coalesce(v_qty, 0) <> 3 then
    raise exception 'ASSERTION 1 FAILED: الرصيد بعد صرف ٢ من ٥ = %، المفروض 3', coalesce(v_qty, -1);
  end if;

  select count(*) into v_moves from public.stock_movements
   where reference_type = 'delivery_note' and reference_id = v_dn;
  if v_moves <> 1 then
    raise exception 'ASSERTION 2 FAILED: حركات الصرف المسجلة = %، المفروض 1', v_moves;
  end if;

  -- الحالة ٢: رصيد ٠، صرف ٢ — لازم يرفض صراحةً وما يغيّرش حاجة
  insert into public.delivery_notes(tenant_id, delivery_number, customer_id, delivery_date, status, warehouse_id)
    values (v_tenant, 'TEST-DN-B', v_cust, current_date, 'draft', v_wh) returning id into v_dn_empty;
  insert into public.delivery_note_items(tenant_id, delivery_id, product_id, ordered_qty, delivered_qty)
    values (v_tenant, v_dn_empty, v_prod_empty, 2, 2);

  begin
    update public.delivery_notes set status = 'delivered' where id = v_dn_empty;
  exception when others then
    if position('STOCK_NOT_AVAILABLE' in SQLERRM) = 0 then
      raise exception 'ASSERTION 3 FAILED: الرفض جه بكود تاني: % (%)', SQLERRM, SQLSTATE;
    end if;
    v_failed := true;
  end;

  if not v_failed then
    raise exception 'ASSERTION 4 FAILED: إذن بلا رصيد عدّى من غير رفض';
  end if;

  select quantity into v_qty from public.product_stock
   where product_id = v_prod_empty and warehouse_id = v_wh;
  if coalesce(v_qty, 0) <> 0 then
    raise exception 'ASSERTION 5 FAILED: رصيد المنتج الفاضي اتغيّر لـ%', v_qty;
  end if;

  raise notice 'PASS: صرف ٢ من ٥ ⇒ 3 · حركة واحدة · ورصيد صفر بيرفض بـSTOCK_NOT_AVAILABLE';
end $$;

rollback;
