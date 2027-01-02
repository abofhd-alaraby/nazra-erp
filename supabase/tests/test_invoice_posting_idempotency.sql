-- اختبار: ترحيل نفس فاتورة المشتريات مرتين بيسيب قيد واحد بس.
--
-- قبل: الملف ده كان مسبارًا — \set ON_ERROR_STOP off، هوية وهمية، فاتورة مش موجودة،
-- وطباعة أعداد. كان بيخرج 0 وهو بيفشل بـ«Not authenticated» (مقاس 2027-01-02 على بناء
-- نضيف). المسبار اللي بيطبع ويخرج صفر مش اختبار.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_invoice_posting_idempotency.sql
-- بيكتب جوه معاملة واحدة وبينتهي بـROLLBACK.
\set ON_ERROR_STOP on

begin;
select set_config('request.headers', '{}', true);

do $$
declare
  t uuid := 'a0000000-0000-0000-0000-000000000001';
  u uuid;
begin
  if not exists (select 1 from public.tenants where id = t) then
    raise exception 'FIXTURE FAILED: الشركة الافتراضية % مش موجودة على القاعدة دي', t;
  end if;
  select ut.user_id into u from public.user_tenants ut where ut.tenant_id = t and ut.is_default limit 1;
  if u is null then
    u := 'b0000000-0000-4000-8000-000000000002';
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'sql-test-invoice@nazra-test.local', 'x', now(), '{"full_name":"مستخدم اختبار الترحيل"}', now(), now());
    insert into public.profiles (id, full_name, is_active) values (u, 'مستخدم اختبار الترحيل', true)
      on conflict (id) do update set is_active = true;
    insert into public.user_tenants (user_id, tenant_id, role, is_default) values (u, t, 'admin', true);
    insert into public.user_roles (user_id, role, tenant_id) values (u, 'admin', t);
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $$;

do $$
declare
  t     uuid := 'a0000000-0000-0000-0000-000000000001';
  sup   uuid;
  p     uuid;
  inv   uuid;
  jdate date;
  j0    integer;
  j1    integer;
  r     jsonb;
begin
  select least(greatest(fp.start_date, current_date), fp.end_date) into jdate
    from public.fiscal_periods fp
   where fp.tenant_id = t and fp.status = 'open'
   order by (fp.start_date <= current_date and fp.end_date >= current_date) desc, fp.start_date desc
   limit 1;
  if jdate is null then
    raise exception 'FIXTURE FAILED: مفيش فترة مالية مفتوحة للشركة %', t;
  end if;

  -- الحسابات: نفس اللي بيعمله تجهيز شركة. من غيرها resolve_posting_account بيرمي NOT_FOUND
  -- والفشل بيبان كأنه عيب في الترحيل.
  if not exists (select 1 from public.posting_account_map where tenant_id = t) then
    perform private.seed_posting_accounts(t);
  end if;

  insert into public.suppliers (tenant_id, name) values (t, 'مورد اختبار التكرار') returning id into sup;
  insert into public.products (tenant_id, name, sku, cost_price, selling_price)
    values (t, 'منتج اختبار التكرار', 'SKU-IDEM-1', 60, 100) returning id into p;

  insert into public.purchase_invoices
    (tenant_id, invoice_number, supplier_id, invoice_date, subtotal, total_amount)
    values (t, 'PINV-IDEM-1', sup, jdate, 200, 200) returning id into inv;
  insert into public.purchase_invoice_items
    (tenant_id, invoice_id, product_id, quantity, unit_price, total_price)
    values (t, inv, p, 2, 100, 200);

  -- فاتورة بلا أمر شراء: بوابة المطابقة بترفض الترحيل إلا بتجاوز معتمد وسبب مسجّل.
  -- الفيكستشر بيعمل التجاوز ده صريحًا بدل ما يتخطى البوابة، والترحيل الأول بيستهلكه.
  insert into public.approval_requests (tenant_id, entity_id, request_type, status, requested_by, reason)
  values (t, inv, 'purchase_invoice_matching_override', 'approved', auth.uid(), 'اختبار التكرار: فاتورة بلا أمر شراء');

  select count(*) into j0 from public.journals where tenant_id = t and source_id = inv;

  r := public.post_purchase_invoice(inv);
  if coalesce((r ->> 'success')::boolean, false) is not true then
    raise exception 'ASSERTION FAILED: الترحيل الأول فشل: %', r;
  end if;

  select count(*) into j1 from public.journals where tenant_id = t and source_id = inv;
  if j1 <> j0 + 1 then
    raise exception 'ASSERTION FAILED: المتوقع قيد واحد بعد الترحيل، والعدد % (قبل %)', j1, j0;
  end if;

  r := public.post_purchase_invoice(inv);
  if coalesce((r ->> 'success')::boolean, false) then
    raise exception 'ASSERTION FAILED: النداء التاني رجّع success — الفاتورة اترحلت مرتين';
  end if;
  if (r ->> 'error') is distinct from 'invalid_status' then
    raise exception 'ASSERTION FAILED: النداء التاني رجّع خطأ غلط: %', r;
  end if;
  if (select count(*) from public.journals where tenant_id = t and source_id = inv) <> j1 then
    raise exception 'ASSERTION FAILED: النداء التاني كتب قيد تاني';
  end if;

  raise notice 'PASS: ترحيل واحد وقيد واحد (%) رغم نداءين', j1;
end $$;

rollback;
