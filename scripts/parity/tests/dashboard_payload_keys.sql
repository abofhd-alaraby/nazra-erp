-- اختبار: مفاتيح الشركة وعلامة السلامة لازم توصل لكل مستخدم، ومع أو بلا صلاحية مال.
--
-- الغلاف بيفلتر رد اللوحة بقايمة سماح صريحة. #96 بيضيف مفتاحين للرد:
--   tenant    = الشركة اللي اتقرأت
--   integrity = علامة سلامة البيانات
-- الاتنين بيانات وصفية مش مبالغ. لو مش في القايمة، المستخدم اللي بلا صلاحية مال
-- بيخسر الشركة وعلامة السلامة، والمفروض يخسر مفاتيح المال بس.
--
-- التشغيل: psql -v ON_ERROR_STOP=1 -f scripts/parity/tests/dashboard_payload_keys.sql
begin;

-- شركة الاختبار
insert into public.tenants (id, name, slug) values ('f0000000-0000-0000-0000-0000000000b1','payload probe','payload-probe')
on conflict (id) do nothing;

-- مستخدم بصلاحية مال (أدمن الشركة)
insert into auth.users (id, email) values ('f0000000-0000-0000-0000-0000000000a1','payload-admin@test.local') on conflict (id) do nothing;
insert into public.profiles (id, full_name, is_active) values ('f0000000-0000-0000-0000-0000000000a1','admin',true) on conflict (id) do update set is_active = true;
insert into public.user_tenants (user_id, tenant_id, role, is_default) values ('f0000000-0000-0000-0000-0000000000a1','f0000000-0000-0000-0000-0000000000b1','admin',true) on conflict do nothing;
insert into public.user_roles (user_id, tenant_id, role) values ('f0000000-0000-0000-0000-0000000000a1','f0000000-0000-0000-0000-0000000000b1','admin') on conflict do nothing;

-- مستخدم بلا صلاحية مال (صف دور موجود، مش أدمن)
insert into auth.users (id, email) values ('f0000000-0000-0000-0000-0000000000a2','payload-sales@test.local') on conflict (id) do nothing;
insert into public.profiles (id, full_name, is_active) values ('f0000000-0000-0000-0000-0000000000a2','sales',true) on conflict (id) do update set is_active = true;
insert into public.user_tenants (user_id, tenant_id, role, is_default) values ('f0000000-0000-0000-0000-0000000000a2','f0000000-0000-0000-0000-0000000000b1','member',true) on conflict do nothing;
-- الدور النظامي مش الأدمن لازم يكون مربوط بدور مخصص (تريجر guard_user_roles_custom_role)
insert into public.custom_roles (id, tenant_id, name, base_role)
values ('f0000000-0000-0000-0000-0000000000c1','f0000000-0000-0000-0000-0000000000b1','payload probe role','sales')
on conflict (id) do nothing;
insert into public.user_roles (user_id, tenant_id, role, custom_role_id)
values ('f0000000-0000-0000-0000-0000000000a2','f0000000-0000-0000-0000-0000000000b1','sales','f0000000-0000-0000-0000-0000000000c1')
on conflict do nothing;

do $$
declare
  v_raw   jsonb;
  v_admin jsonb;
  v_sales jsonb;
  k       text;
  v_checked int := 0;
begin
  -- الرد الداخلي (قبل البوابة): ده اللي #96 بيغيّره.
  -- لازم يتقرا في سياق مستخدم: من غير claims الشركة مش بتتحل، والرد بيرجع
  -- {"error":"no_tenant"} — وساعتها غياب المفاتيح مالوش علاقة بالبوابة.
  set local request.jwt.claims = '{"sub":"f0000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
  v_raw := public._money_impl_get_dashboard_overview();
  v_admin := public.get_dashboard_overview();

  set local request.jwt.claims = '{"sub":"f0000000-0000-0000-0000-0000000000a2","role":"authenticated"}';
  v_sales := public.get_dashboard_overview();

  -- ١) كل مفتاح وصفي موجود في الرد الداخلي لازم يوصل للمستخدمين الاتنين.
  --    الاختبار مربوط بالمصدر: قبل #96 المفاتيح مش موجودة أصلًا فمفيش ادعاء،
  --    وبعد #96 لو الغلاف حجبها بيفشل فورًا.
  -- الغياب يفشل. SKIP مسموح في حالة واحدة بس: الغلاف نفسه مش موجود في البناء،
  -- ساعتها مفيش ادعاء عن محتوى رد مش موجود.
  if to_regprocedure('public.get_dashboard_overview()') is null
     or to_regprocedure('public._money_impl_get_dashboard_overview()') is null then
    raise notice 'SKIP: الغلاف أو الجسم مش موجود في البناء — الاختبار مش بيتطبق';
    return;
  end if;

  foreach k in array array['tenant','integrity'] loop
    if v_raw ? k is not true then
      raise exception 'PAYLOAD_KEY_ABSENT (%): الغلاف موجود والمفتاح مش في الرد الداخلي — الغياب فشل مش SKIP', k;
    end if;
    v_checked := v_checked + 1;
    if v_admin ? k is not true then
      raise exception 'PAYLOAD_KEY_MISSING (%): مستخدم بصلاحية مال مش شايف المفتاح', k;
    end if;
    if v_sales ? k is not true then
      raise exception 'PAYLOAD_KEY_MISSING (%): مستخدم بلا صلاحية مال مش شايف المفتاح', k;
    end if;
  end loop;

  -- ٢) مفاتيح المال هي اللي بتتخفي، مش الوصفية
  if v_raw ? 'today_revenue' is true then
    if v_admin ? 'today_revenue' is not true then
      raise exception 'PAYLOAD_ADMIN_NO_MONEY: مستخدم بصلاحية مال مش شايف today_revenue';
    end if;
    if v_sales ? 'today_revenue' then
      raise exception 'PAYLOAD_MONEY_LEAK: مستخدم بلا صلاحية مال شايف today_revenue';
    end if;
  else
    raise notice 'SKIP: today_revenue مش في الرد الداخلي — مفيش ادعاء عنه';
  end if;

  raise notice 'OK: فُحص % مفتاح وصفي — الموجود في الرد الداخلي وصل للاتنين، والمبلغ متحجب لغير المصرّح', v_checked;
end $$;

rollback;
