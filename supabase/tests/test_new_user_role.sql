-- اختبار: إنشاء مستخدم جديد ما بيديش صلاحية تلقائية.
--
-- قبل 2027-01-02 كان الملف مسبارًا: \set ON_ERROR_STOP off، بيطبع caseA_role/caseB_role
-- ويخرج صفر مهما حصل — وطبع فعلًا caseA_role=none وcaseB_role غير موجود وهو «ناجح».
--
-- التوقع اللي كان مكتوب في تعليق الملف (مستخدم جديد = admin لشركته، والمدعو = مشاهدة فقط)
-- مش منفّذ في القاعدة: التريجر الوحيد على auth.users هو handle_new_user، وبينشئ profiles
-- وبس (مقاس 2027-01-02 على بناء من الميجريشنات). مسار التسجيل اللي بيدي admin هو مسار
-- التطبيق اللي بينادي provision_tenant، ومالوش تريجر هنا. فالاختبار بيثبت اللي القاعدة
-- بتضمنه فعلًا، والفرق مكتوب هنا بدل ما يتخفي.
--
-- التشغيل: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/test_new_user_role.sql
\set ON_ERROR_STOP on

begin;
select set_config('request.headers', '{}', true);

do $$
declare
  t    uuid := 'a0000000-0000-0000-0000-000000000001';
  a    uuid := 'c0000000-0000-4000-8000-00000000000a';  -- مستخدم جديد بلا شركة
  b    uuid := 'c0000000-0000-4000-8000-00000000000b';  -- مدعو، ليه عضوية افتراضية
  n    integer;
begin
  if not exists (select 1 from public.tenants where id = t) then
    raise exception 'FIXTURE FAILED: الشركة الافتراضية % مش موجودة', t;
  end if;

  -- (أ) مستخدم جديد تمامًا: بروفايل واحد، وبلا دور وبلا عضوية.
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
  values (a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'newbie@nazra-test.local', 'x', now(), '{"full_name":"مستخدم جديد"}', now(), now());

  select count(*) into n from public.profiles where id = a;
  if n <> 1 then
    raise exception 'ASSERTION FAILED: المتوقع بروفايل واحد للمستخدم الجديد، والموجود %', n;
  end if;
  if exists (select 1 from public.user_roles where user_id = a) then
    raise exception 'ASSERTION FAILED: المستخدم الجديد أخد دور تلقائي — الصلاحية الافتراضية لازم تكون صفر';
  end if;
  if exists (select 1 from public.user_tenants where user_id = a) then
    raise exception 'ASSERTION FAILED: المستخدم الجديد اتضم لشركة تلقائيًا';
  end if;

  -- (ب) مدعو عنده عضوية افتراضية قبل الإنشاء: لسه ما بيدخلش admin.
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
  values (b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'invited@nazra-test.local', 'x', now(), '{"full_name":"مستخدم مدعو"}', now(), now());
  insert into public.user_tenants (user_id, tenant_id, role, is_default) values (b, t, 'sales', true);

  if exists (select 1 from public.user_roles where user_id = b and role = 'admin') then
    raise exception 'ASSERTION FAILED: المدعو أخد admin تلقائيًا';
  end if;

  raise notice 'PASS: مستخدم جديد = بروفايل بلا صلاحيات · مدعو = بلا admin تلقائي';
end $$;

rollback;
