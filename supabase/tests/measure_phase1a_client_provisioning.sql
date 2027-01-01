-- =====================================================================
-- قياس: مسار تجهيز شركة كاملة من سطح العميل — قبل وبعد الإغلاق
--
-- الاستخدام (على نسخة من المنشورة، مش على المنشورة):
--   psql "$DB" -f supabase/tests/measure_phase1a_client_provisioning.sql
--
-- السكربت كله في معاملة واحدة وبينتهي بـ ROLLBACK: القاعدة بتفضل زي ما هي.
-- بيرفض يشتغل لو اسم القاعدة postgres (اسم قاعدة المنشورة).
--
-- اللي بيقيسه:
--   أ) حالة المنشورة: المنح مفتوح، والتسجيل بيعمل شركة فاضية، والتجهيز الكامل
--      قابل للنداء من جلسة authenticated لحساب مش عضو في شركة.
--   ب) بعد #91: التسجيل بقى بروفايل بس — وبكده نفس النداء بقى بيعمل شركة
--      متجهزة بالكامل من غير موافقة (الثقب اللي المراجعة لقيته).
--   ج) بعد الإغلاق: نفس النداء بيترفض، ومسار الموافقة (مالك المنصة) لسه شغال.
--   د) بعد التراجع: الباب بيرجع يتفتح — يعني التراجع كامل.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on

begin;

do $head$
begin
  raise notice 'MEASURE db=% · server=%', current_database(), current_setting('server_version');
  if current_database() = 'postgres' then
    raise exception 'MEASURE ABORTED: القاعدة دي اسمها postgres — دي المنشورة، والقياس بيتعمل على نسخة.';
  end if;
end
$head$;

create temp table m_res (step text, ok boolean, detail text);
grant all on m_res to public;

-- =====================================================================
-- أ) حالة المنشورة
-- =====================================================================
insert into m_res
select 'A1 handle_new_user = نص المنشورة',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) = '672dc9c51f15e54770de0a4b42e91b7e',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));

insert into m_res
select 'A2 المنشورة: provision_tenant ممنوحة لauthenticated',
       has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE'),
       'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') ||
       ' · anon_execute=' || has_function_privilege('anon', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

-- أ٣) التسجيل على المنشورة: بيعمل شركة، وفاضية
do $a3$
declare
  u1 uuid := gen_random_uuid();
  v_tid uuid;
  v_acc int;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u1, 'measure-a1@example.test', '{"full_name":"Measure A1"}'::jsonb, now(), now());

  select ut.tenant_id into v_tid from public.user_tenants ut where ut.user_id = u1 limit 1;
  select count(*) into v_acc from public.chart_of_accounts c where c.tenant_id = v_tid;

  insert into m_res values ('A3 المنشورة: التسجيل بيعمل شركة (تريجر)', v_tid is not null,
    'tenant=' || coalesce(v_tid::text, '(null)'));
  insert into m_res values ('A4 المنشورة: الشركة اللي بتتولد فاضية', coalesce(v_acc,0) = 0,
    'chart_of_accounts=' || coalesce(v_acc,0));
  perform set_config('m.a3_user', u1::text, true);
end
$a3$;

-- أ٥) التجهيز الكامل من جلسة authenticated لحساب مش عضو في أي شركة
do $a5$
declare
  u2 uuid := gen_random_uuid();
  v_res jsonb;
  v_tid uuid;
  v_acc int;
  v_per int;
  v_err text;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u2, 'measure-a2@example.test', '{"full_name":"Measure A2"}'::jsonb, now(), now());
  -- نشيل العضوية اللي التريجر عملها: بنمثّل حساب مالوش شركة (زي حساب اتشالت
  -- عضويته، أو حساب اتعمل من برّه التريجر).
  delete from public.user_tenants where user_id = u2;
  delete from public.user_roles where user_id = u2;

  perform set_config('request.jwt.claim.sub', u2::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح أ', 'مالك أ');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  v_tid := nullif(v_res ->> 'tenant_id','')::uuid;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = v_tid;
  select count(*) into v_per from public.fiscal_periods where tenant_id = v_tid;

  insert into m_res values ('A5 المنشورة: نداء provision_tenant من جلسة عميل بيعمل شركة كاملة',
    v_err is null and v_acc > 0,
    coalesce('tenant=' || v_tid::text || ' · accounts=' || v_acc || ' · periods=' || v_per, 'error=' || v_err));
  perform set_config('m.a5_user', u2::text, true);
  perform set_config('m.a5_res', coalesce(v_res::text, v_err), true);
end
$a5$;

-- =====================================================================
-- ب) تطبيق #91 (إقفال التسجيل + سياق التجهيز) — من غير أي تعديل
-- =====================================================================
\ir ../migrations/20261231060000_phase1_signup_lockdown.sql
\ir ../migrations/20261231060100_provisioning_tenant_context.sql

insert into m_res
select 'B1 بعد #91: handle_new_user بقت نسخة الحزمة',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) = '8f3ce1db88da13ad3cec09116968cf03',
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));

do $b2$
declare
  u3 uuid := gen_random_uuid();
  v_mem int;
  v_res jsonb;
  v_tid uuid;
  v_acc int;
  v_err text;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u3, 'measure-b1@example.test', '{"full_name":"Measure B1"}'::jsonb, now(), now());
  select count(*) into v_mem from public.user_tenants where user_id = u3;
  insert into m_res values ('B2 بعد #91: التسجيل بيعمل بروفايل بس (٠ عضوية)', v_mem = 0, 'memberships=' || v_mem);

  -- نفس النداء اللي كان بيعمل شركة قبل #91 — دلوقتي على حساب جديد تمامًا
  perform set_config('request.jwt.claim.sub', u3::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح ب', 'مالك ب');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  v_tid := nullif(v_res ->> 'tenant_id','')::uuid;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = v_tid;

  insert into m_res values ('B3 الثقب: بعد #91 حساب جديد بيعمل شركة متجهزة من المتصفح',
    v_err is null and v_acc > 0,
    coalesce('tenant=' || v_tid::text || ' · accounts=' || v_acc, 'error=' || v_err));
  perform set_config('m.b3_user', u3::text, true);
end
$b2$;

-- =====================================================================
-- ج) تطبيق الإغلاق
-- =====================================================================
\ir ../migrations/20261231070000_phase1a_client_provisioning_close.sql

insert into m_res
select 'C1 provision_tenant اتسحبت من authenticated',
       not has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE'),
       'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

do $c2$
declare
  u4 uuid := gen_random_uuid();
  v_res jsonb;
  v_err text;
  v_tid uuid;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u4, 'measure-c1@example.test', '{"full_name":"Measure C1"}'::jsonb, now(), now());

  perform set_config('request.jwt.claim.sub', u4::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح ج', 'مالك ج');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  insert into m_res values ('C2 بعد الإغلاق: نفس النداء بيترفض',
    v_err is not null, 'error=' || coalesce(v_err, 'نجح! res=' || v_res::text));

  -- مسار الموافقة: مالك المنصة بيجهّز للحساب نفسه
  select user_id into v_tid from public.platform_admins where is_active limit 1;
  perform set_config('request.jwt.claim.sub', v_tid::text, true);
  set local role authenticated;
  begin
    v_res := public.platform_provision_tenant(u4, 'شركة معتمدة ج', 'مالك ج');
    v_err := null;
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
    v_res := null;
  end;
  reset role;

  insert into m_res values ('C3 مسار الموافقة (مالك المنصة) لسه بجهّز شركة كاملة',
    v_err is null and (v_res ->> 'tenant_id') is not null,
    coalesce('tenant=' || (v_res ->> 'tenant_id'), 'error=' || v_err));
  perform set_config('m.c3_user', u4::text, true);
end
$c2$;

do $c4$
declare
  u5 uuid;
  v_err text;
begin
  u5 := current_setting('m.c3_user')::uuid;
  perform set_config('request.jwt.claim.sub', u5::text, true);
  set local role authenticated;
  begin
    insert into public.tenants (name, slug) values ('شركة بإدخال مباشر', 'direct-insert-' || substr(u5::text,1,6));
    v_err := null;
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  insert into m_res values ('C4 الكتابة المباشرة على tenants من المتصفح مرفوضة', v_err is not null,
    coalesce(v_err, 'نجح!'));
end
$c4$;

-- =====================================================================
-- د) التراجع — الباب بيرجع يتفتح (يعني التراجع كامل)
-- =====================================================================
\ir ../rollbacks/20261231070000_phase1a_client_provisioning_close.rollback.sql

do $d$
declare
  u6 uuid := gen_random_uuid();
  v_res jsonb;
  v_err text;
  v_acc int;
begin
  insert into m_res
  select 'D1 التراجع رجّع منح provision_tenant لauthenticated',
         has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE'),
         'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u6, 'measure-d1@example.test', '{"full_name":"Measure D1"}'::jsonb, now(), now());
  perform set_config('request.jwt.claim.sub', u6::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح د', 'مالك د');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = nullif(v_res ->> 'tenant_id','')::uuid;

  insert into m_res values ('D2 بعد التراجع: النداء رجع بيعمل شركة كاملة',
    v_err is null and v_acc > 0, coalesce('accounts=' || v_acc, 'error=' || v_err));
end
$d$;

-- =====================================================================
-- النتيجة
-- =====================================================================
\echo '=== نتائج القياس ==='
select step as "الخطوة", case when ok then 'OK' else 'FAIL' end as "النتيجة", detail as "التفصيل" from m_res order by step;
select count(*) filter (where ok) as ok, count(*) filter (where not ok) as failed, count(*) as total from m_res;

do $fin$
declare
  v_failed int;
begin
  select count(*) into v_failed from m_res where not ok;
  if v_failed > 0 then
    raise exception 'MEASURE: % خطوة فشلت', v_failed;
  end if;
  raise notice 'MEASURE: كل الخطوات نجحت — القاعدة بترجع لحالتها (ROLLBACK)';
end
$fin$;

rollback;
