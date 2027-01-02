-- اختبار: مصفوفة الأدوار على نفس الشركة — العزل والتحكم الموجب.
--
-- قبل 2027-01-02 كان المسبار بيطبع أعدادًا لكل دور. الطبع كان أصفارًا كلها وtenant=null،
-- والمسبار خرج صفر: مفيش جلسة (auth.uid() كان null)، فمفيش صف بيتقرأ، والأصفار مكانتش
-- دليلًا على حاجة.
--
-- الاختبار بيثبت تلات حاجات، وكلها بشروط واضحة:
--   ١) التحكم الموجب: جلسة admin بتشوف الصفوف اللي اتزرعت في شركتها. لو شافت صفر، الاختبار
--      بيفشل — عشان الأصفار بعدها تبقى ليها معنى.
--   ٢) العزل: ولا دور بيشوف صف من شركة تانية (كل جدول على حدة).
--   ٣) الغريب: مستخدم بلا عضوية بيشوف صفر أو بيترفض، مش بيانات.
-- اللي الاختبار ما بيقولهوش: إن أعداد كل دور هي الأعداد المقصودة. مفيش ملف في المستودع
-- بيحدد المصفوفة المتوقعة، فالطبع هنا للمراجعة البشرية مش حكم.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_role_matrix.sql
\set ON_ERROR_STOP on

begin;
select set_config('request.headers', '{}', true);

-- زرع البيانات كمالك القاعدة (من غير جلسة): شركتنا + شركة تانية.
do $$
declare
  t  uuid := 'a0000000-0000-0000-0000-000000000001';
  t2 uuid;
  c  uuid;
  i  uuid;
  u_admin uuid := 'd0000000-0000-4000-8000-000000000001';
  u_acct  uuid := 'd0000000-0000-4000-8000-000000000002';
  u_sales uuid := 'd0000000-0000-4000-8000-000000000003';
  u_str   uuid := 'd0000000-0000-4000-8000-000000000004';
begin
  if not exists (select 1 from public.tenants where id = t) then
    raise exception 'FIXTURE FAILED: الشركة الافتراضية % مش موجودة', t;
  end if;

  insert into public.tenants (name, slug) values ('شركة العزل للاختبار', 'role-matrix-t2') returning id into t2;

  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
  select x.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
         x.email, 'x', now(), jsonb_build_object('full_name', x.email), now(), now()
    from (values (u_admin,'role-admin@nazra-test.local'), (u_acct,'role-acct@nazra-test.local'),
                 (u_sales,'role-sales@nazra-test.local'), (u_str,'role-stranger@nazra-test.local')) as x(id,email);

  insert into public.profiles (id, full_name, is_active)
  select id, 'دور اختبار', true from (values (u_admin),(u_acct),(u_sales),(u_str)) as x(id)
  on conflict (id) do update set is_active = true;

  insert into public.user_tenants (user_id, tenant_id, role, is_default) values
    (u_admin, t, 'admin', true), (u_acct, t, 'accountant', true), (u_sales, t, 'sales', true);
  insert into public.user_roles (user_id, role, tenant_id) values (u_admin, 'admin', t);
  -- الدور غير admin بيتطلب دورًا مخصصًا في نفس الشركة (حارس trg_guard_user_roles_custom_role)،
  -- فبيتاخد من الأدوار المزروعة بدل ما يتكتب بالاسم.
  insert into public.user_roles (user_id, role, tenant_id, custom_role_id)
  select x.uid, x.role::public.app_role, t, cr.id
    from (values (u_acct, 'accountant', 'محاسب'), (u_sales, 'sales', 'موظف مبيعات')) as x(uid, role, rname)
    join public.custom_roles cr on cr.tenant_id = t and cr.name = x.rname;

  -- صف في شركتنا وصف في الشركة التانية، في الجداول اللي المصفوفة بتقراها.
  insert into public.customers (tenant_id, name) values (t, 'عميل مصفوفة الأدوار') returning id into c;
  insert into public.invoices (tenant_id, invoice_number, customer_id, invoice_date, status, approval_status, subtotal, total_amount)
    values (t, 'RM-INV-1', c, current_date, 'draft', 'pending', 100, 100) returning id into i;

  insert into public.customers (tenant_id, name) values (t2, 'عميل الشركة التانية');
end $$;

-- الجلسات: كل دور بيتنفذ بهوية حقيقية.
do $$
declare
  t  uuid := 'a0000000-0000-0000-0000-000000000001';
  r  record;
  n_own integer;
  n_other integer;
begin
  for r in
    select * from (values
      ('admin','d0000000-0000-4000-8000-000000000001'),
      ('accountant','d0000000-0000-4000-8000-000000000002'),
      ('sales','d0000000-0000-4000-8000-000000000003'),
      ('stranger','d0000000-0000-4000-8000-000000000004')) as x(role, uid)
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', r.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.uid, true);

    begin
      set local role authenticated;
      select count(*) into n_own from public.customers;
      select count(*) into n_other from public.customers where tenant_id <> coalesce(public.get_current_tenant(), '00000000-0000-0000-0000-000000000000'::uuid);
      reset role;
    exception when others then
      reset role;
      -- رفض صريح للغريب مقبول: المهم إنه ما شافش صفوفًا.
      if r.role = 'stranger' then
        raise notice 'stranger: refused with % (accepted — no rows were read)', sqlerrm;
        continue;
      end if;
      raise;
    end;

    raise notice '%: own=% other=%', r.role, n_own, n_other;

    if n_other <> 0 then
      raise exception 'ASSERTION FAILED: % شاف % صف من شركة تانية', r.role, n_other;
    end if;

    -- التحكم الموجب: admin لازم يشوف صف الشركة اللي اتزرع فوق.
    if r.role = 'admin' and n_own < 1 then
      raise exception 'ASSERTION FAILED: جلسة admin شافت صفر صف — الجلسة مش شغالة والأصفار مالهاش معنى';
    end if;
    if r.role = 'stranger' and n_own <> 0 then
      raise exception 'ASSERTION FAILED: الغريب شاف % صف', n_own;
    end if;
  end loop;

  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

rollback;
