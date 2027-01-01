-- 20261231070000_phase1a_client_provisioning_close.sql
--
-- الغرض: سد المسار الكامل لتجهيز شركة من سطح العميل.
--
-- المراجعة على #91 لقيت إن الحزمة شالت إنشاء الشركة من تريجر التسجيل، لكن
-- public.provision_tenant لسه EXECUTE لـauthenticated على المنشورة، وبينده
-- private.provision_tenant_core اللي بيبني شركة كاملة (دليل حسابات + فترات +
-- أدوار + ترحيل). يعني أي حساب بيسجل دخول يقدر يندّه من المتصفح
-- (POST /rest/v1/rpc/provision_tenant) ويطلع شركة متجهزة من غير أي موافقة.
--
-- اللي الملف ده بيعمله:
--   ١) provision_tenant يبقى مسار الخادم بس (service_role)، وأي نداء من
--      المتصفح بيترفض بصلاحية مش بخطأ غامض.
--   ٢) مسار الموافقة الصريح: platform_provision_tenant(المالك المستهدف, …) —
--      مالك المنصة بس، بيسجل في platform_audit_logs، وبيستخدم نفس
--      private.provision_tenant_core (مفيش نسخة تانية من منطق التجهيز).
--   ٣) حارس أخير: الملف بيتوقف لو فيه أي دالة تانية في public لسه ممنوحة
--      لـauthenticated وبتوصل لـprovision_tenant_core أو بتكتب في tenants.
--
-- مفيش أي كتابة على المنشورة من الملف ده. بيتطبق على قاعدة قياس أو بناء الأول.
-- التراجع: supabase/rollbacks/20261231070000_phase1a_client_provisioning_close.rollback.sql

-- ---------------------------------------------------------------------------
-- 0) الحارس: لازم الحزمة اللي قبله تكون مطبقة (handle_new_user نسخة #91)
-- ---------------------------------------------------------------------------
do $guard$
declare
  v_def text;
  v_md5 text;
begin
  v_def := pg_get_functiondef('public.handle_new_user()'::regprocedure);
  v_md5 := md5(v_def);

  raise notice 'PHASE1A_CLOSE: db=% handle_new_user md5=% len=%', current_database(), v_md5, length(v_def);

  -- 8f3ce1db = نسخة #91 (بروفايل بس). 44ee4017 = نفس النسخة على بناء نضيف.
  if v_md5 not in ('8f3ce1db88da13ad3cec09116968cf03',
                   '44ee4017256e80aff75f319cf064489b') then
    raise exception 'PHASE1A_CLOSE_GUARD: handle_new_user مش نسخة #91 (md5=%) — الملف ده فوق #91 بس', v_md5
      using hint = 'طبق 20261231060000_phase1_signup_lockdown.sql الأول.';
  end if;

  if to_regprocedure('private.provision_tenant_core(uuid,text,text,text,integer)') is null then
    raise exception 'PHASE1A_CLOSE_GUARD: private.provision_tenant_core مش موجودة';
  end if;
end
$guard$;


-- ---------------------------------------------------------------------------
-- 1) provision_tenant — مسار الخادم بس.
--    النص بيتغير كمان مش بس الصلاحية: لو حد رجّع المنح بالغلط، الدالة نفسها
--    بترفض أي نداء من متصفح (auth.uid() موجود ومش مالك منصة).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.provision_tenant(
  _company_name text,
  _owner_full_name text DEFAULT NULL::text,
  _slug text DEFAULT NULL::text,
  _trial_days integer DEFAULT 14
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  -- سطح العميل مقفول. التجهيز بيتم بعد الموافقة، من مسار المنصة
  -- (platform_provision_tenant) أو من الخادم بـservice_role.
  raise exception 'SELF_SERVICE_PROVISIONING_CLOSED: تجهيز الشركات مش من سطح العميل — بيتعمل بعد الموافقة من مالك المنصة'
    using errcode = '42501',
    hint = 'استخدم platform_provision_tenant من شاشة المنصة، أو service_role من الخادم.';
end;
$function$;

revoke all on function public.provision_tenant(text, text, text, integer) from public, anon, authenticated;
grant execute on function public.provision_tenant(text, text, text, integer) to service_role;


-- ---------------------------------------------------------------------------
-- 2) مسار الموافقة: مالك المنصة بيجهّز شركة لحساب معيّن (المقدّم اللي اتوافق
--    على طلبه). نفس منطق التجهيز بالظبط — provision_tenant_core — مش نسخة
--    تانية، عشان الشركة اللي بتطلع من المسار الرسمي تفضل متطابقة.
-- ---------------------------------------------------------------------------
create or replace function public.platform_provision_tenant(
  p_owner uuid,
  p_company_name text,
  p_owner_full_name text default null,
  p_slug text default null,
  p_trial_days integer default 14
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_res jsonb;
begin
  if v_uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not public.is_platform_admin(v_uid) then
    raise exception 'NOT_PLATFORM_ADMIN' using errcode = '42501';
  end if;
  if p_owner is null then
    raise exception 'OWNER_REQUIRED' using errcode = '22023',
      hint = 'التجهيز بيتم لحساب معيّن بعد الموافقة على طلبه.';
  end if;

  v_res := private.provision_tenant_core(p_owner, p_company_name, p_owner_full_name, p_slug, p_trial_days);

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (v_uid, 'provision_tenant', 'tenant', (v_res ->> 'tenant_id'),
          jsonb_build_object('owner', p_owner, 'company_name', p_company_name,
                             'trial_days', p_trial_days));

  return v_res;
end;
$function$;

revoke all on function public.platform_provision_tenant(uuid, text, text, text, integer) from public, anon;
grant execute on function public.platform_provision_tenant(uuid, text, text, text, integer) to authenticated, service_role;


-- ---------------------------------------------------------------------------
-- 3) حارس النهاية: مفيش دالة تانية في public ممنوحة للمتصفح وبتوصل للتجهيز
--    أو بتكتب في tenants. لو ظهرت واحدة، الملف بيتوقف بدل ما يبان مقفول
--    وهو مفتوح من باب تاني.
-- ---------------------------------------------------------------------------
do $post$
declare
  v_leak text;
begin
  select string_agg(p.oid::regprocedure::text, ' · ')
    into v_leak
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.prokind = 'f'
     and p.proname not in ('provision_tenant', 'platform_provision_tenant', 'handle_new_user')
     and has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and (p.prosrc ilike '%provision_tenant_core%'
          or p.prosrc ilike '%insert into public.tenants%'
          or p.prosrc ilike '%insert into tenants%')
     -- المسارات المحمية داخليًا بحارس مالك المنصة مقبولة: الحارس هو اللي بيحميها
     and p.prosrc not ilike '%is_platform_admin%';

  if v_leak is not null then
    raise exception 'PHASE1A_CLOSE_POST: دوال لسه بتفتح التجهيز للمتصفح: %', v_leak;
  end if;

  if has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') then
    raise exception 'PHASE1A_CLOSE_POST: provision_tenant لسه ممنوحة لauthenticated';
  end if;

  raise notice 'PHASE1A_CLOSE: provision_tenant authenticated_execute=false · platform_provision_tenant موجودة';
end
$post$;
