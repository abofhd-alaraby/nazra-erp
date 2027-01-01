-- 20270102100200_provisioning_tenant_context.sql
--
-- الغرض: فك عقدة ظهرت في القياس على نسخة مطابقة للمنشورة، ومش من الحزمة دي:
-- تجهيز شركة جديدة لمستخدم لسه من غير شركة كان بيقع بـ NO_TENANT_CONTEXT.
--
-- المسار اللي بيفشل: private.provision_tenant_core بيعمل insert على tenants →
-- تريجرات القراءة بتاعت الشركة (guard_tenant_write على fiscal_periods وset_tenant_id_default
-- على activity_logs) بتنادي public.get_current_tenant() → مفيش عضوية لسه → raise 42501
-- → العملية كلها بترجع. يعني «المسار الصح اللي بيزرع ٣١ حساب» مش شغال لأي حساب جديد.
--
-- المفارقة: guard_tenant_write نفسها مكتوب فيها بالحرف «مسار تسجيل/تجهيز: الشركة لسه
-- مش موجودة» وبترجع null لما السياق يبقى null — بس get_current_tenant بترفع خطأ بدل
-- ما ترجع null، فالسطر اللي بعدها مابيتنفذش أبدًا.
--
-- اللي بيتغير (تلات كائنات):
--   1) private.current_tenant_or_null() — قراءة سياق الشركة من غير رفع خطأ (جديدة).
--   2) public.set_tenant_id_default() — بتستخدمها بدل get_current_tenant.
--   3) public.guard_tenant_write() — بتستخدمها بدل get_current_tenant.
-- public.get_current_tenant() نفسها مابتتلمسش: نداء المتصفح لسه بياخد NO_TENANT_CONTEXT.
--
-- البصمات المرجعية على المنشورة:
--   set_tenant_id_default  b4e6e3919b604fe53f513c3c38639a3a
--   guard_tenant_write     ccfee9a62b9df786064e143563861230
-- بعد التطبيق:
--   set_tenant_id_default  4432237b2a23b444b6d6fd898ca5bd46
--   guard_tenant_write     026379995b63fe5427af7acf25d578a0
--   current_tenant_or_null ae0a361ca6daae807c617b28000a70bd
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $guard$
declare
  v_set text;
  v_grd text;
begin
  v_set := md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure));
  v_grd := md5(pg_get_functiondef('public.guard_tenant_write()'::regprocedure));
  raise notice 'PROVCTX: db=% set_tenant_id_default md5=% guard_tenant_write md5=%', current_database(), v_set, v_grd;
  if v_set not in ('b4e6e3919b604fe53f513c3c38639a3a', '4432237b2a23b444b6d6fd898ca5bd46') then
    -- قاعدة فيها بيانات = قاعدة حقيقية: الحارس بيفشل. قاعدة بناء من الصفر (مفيش
    -- مستخدمين ولا شركات) مفيش فيها «منشورة» تقارن بيها، فبتتخطى بنداء صريح
    -- SKIPPED بدل ما تعدّي في صمت.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'PROVCTX_GUARD: set_tenant_id_default مختلفة عن المنشورة (md5=%)', v_set;
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build set_tenant_id_default md5=%', v_set;
  end if;
  if v_grd not in ('ccfee9a62b9df786064e143563861230', '026379995b63fe5427af7acf25d578a0') then
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'PROVCTX_GUARD: guard_tenant_write مختلفة عن المنشورة (md5=%)', v_grd;
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build guard_tenant_write md5=%', v_grd;
  end if;
end
$guard$;

create or replace function private.current_tenant_or_null()
returns uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select ut.tenant_id
    from public.user_tenants ut
   where ut.user_id = auth.uid() and ut.is_default = true
   limit 1;
$function$;

CREATE OR REPLACE FUNCTION public.set_tenant_id_default()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.tenant_id IS NULL THEN
    -- بيسأل عن سياق الشركة من غير ما يرفع خطأ: مسار تجهيز شركة جديدة بيكتب
    -- قبل ما العضوية تتوجد، وساعتها السياق بيبقى NULL وده مقبول.
    NEW.tenant_id := private.current_tenant_or_null();
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_tenant_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _tenant uuid;
  _state  text;
begin
  -- service_role / postgres / مهمة صيانة: مفيش مستخدم في الجلسة، مفيش حارس.
  if auth.uid() is null then
    return null;
  end if;
  -- مالك المنصة مش عضو في أي شركة؛ كتابته بتمر من دوال المنصة.
  if public.is_platform_admin(auth.uid()) then
    return null;
  end if;

  -- كان بينده get_current_tenant، وهي بترفع NO_TENANT_CONTEXT لما مفيش عضوية —
  -- فكان بيمنع مسار تجهيز شركة جديدة (وهو مسار مقصود يعدي، زي ما التعليق تحت بيقول).
  _tenant := private.current_tenant_or_null();
  if _tenant is null then
    return null; -- مسار تسجيل/تجهيز: الشركة لسه مش موجودة، provision_tenant بيتحقق بنفسه
  end if;

  _state := public.tenant_subscription_state(_tenant);
  if public.tenant_is_writable(_tenant) then
    return null;
  end if;

  raise exception 'TENANT_READ_ONLY: الشركة في وضع «%» — % على % مرفوض. البيانات محفوظة، ومفيش مسح.',
    _state, TG_OP, TG_TABLE_NAME
    using errcode = '42501',
          hint = 'القراءة شغالة. الكتابة بترجع بعد تجديد الاشتراك.';
end;
$function$;


do $post$
declare
  v_set text;
  v_grd text;
begin
  v_set := md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure));
  v_grd := md5(pg_get_functiondef('public.guard_tenant_write()'::regprocedure));
  if v_set <> '4432237b2a23b444b6d6fd898ca5bd46' then
    raise exception 'PROVCTX_POST: بصمة set_tenant_id_default بعد التطبيق مختلفة (md5=%)', v_set;
  end if;
  if v_grd <> '026379995b63fe5427af7acf25d578a0' then
    raise exception 'PROVCTX_POST: بصمة guard_tenant_write بعد التطبيق مختلفة (md5=%)', v_grd;
  end if;
  if md5(pg_get_functiondef('private.current_tenant_or_null()'::regprocedure)) <> 'ae0a361ca6daae807c617b28000a70bd' then
    raise exception 'PROVCTX_POST: بصمة current_tenant_or_null مختلفة';
  end if;
  raise notice 'PROVCTX: التلات كائنات اتطبقوا بالبصمات المتوقعة';
end
$post$;
