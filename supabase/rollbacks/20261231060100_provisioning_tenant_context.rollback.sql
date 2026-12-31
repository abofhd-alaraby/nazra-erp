-- 20261231060100_provisioning_tenant_context.rollback.sql
--
-- رجوع تعديل سياق التجهيز: بيرجّع set_tenant_id_default وguard_tenant_write لنص
-- المنشورة حرفيًا (b4e6e3919b604fe53f513c3c38639a3a · ccfee9a62b9df786064e143563861230)،
-- وب يشيل private.current_tenant_or_null.
-- آمن لو اتشغل مرتين.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $rollback_guard$
declare
  v_set text;
  v_grd text;
begin
  v_set := md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure));
  v_grd := md5(pg_get_functiondef('public.guard_tenant_write()'::regprocedure));
  raise notice 'ROLLBACK PROVCTX: db=%, set=%, guard=%', current_database(), v_set, v_grd;
  if v_set not in ('b4e6e3919b604fe53f513c3c38639a3a', '4432237b2a23b444b6d6fd898ca5bd46') then
    raise exception 'ROLLBACK_GUARD: set_tenant_id_default مش من الحزمة ولا من المنشورة (md5=%)', v_set;
  end if;
  if v_grd not in ('ccfee9a62b9df786064e143563861230', '026379995b63fe5427af7acf25d578a0') then
    raise exception 'ROLLBACK_GUARD: guard_tenant_write مش من الحزمة ولا من المنشورة (md5=%)', v_grd;
  end if;
end
$rollback_guard$;

CREATE OR REPLACE FUNCTION public.set_tenant_id_default()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.tenant_id IS NULL THEN
    NEW.tenant_id := public.get_current_tenant();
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

  _tenant := public.get_current_tenant();
  if _tenant is null then
    return null; -- مسار تسجيل/تجهيز: الشركة لسه مش موجودة، provision_tenant بيتحقق بنفسه
  end if;

  _state := public.tenant_subscription_state(_tenant);
  -- القائمة في مكان واحد: tenant_is_writable. أي حالة تتضاف ليها بتتضاف هنا
  -- تلقائيًا — النسخة القديمة كان فيها قائمة تانية جوه الحارس، فحالة «سماح»
  -- اتضافت في الدالة وفاضلة مرفوضة في التريجر.
  if public.tenant_is_writable(_tenant) then
    return null;
  end if;

  raise exception 'TENANT_READ_ONLY: الشركة في وضع «%» — % على % مرفوض. البيانات محفوظة، ومفيش مسح.',
    _state, TG_OP, TG_TABLE_NAME
    using errcode = '42501',
          hint = 'القراءة شغالة. الكتابة بترجع بعد تجديد الاشتراك.';
end
$function$;

drop function if exists private.current_tenant_or_null();

do $post$
begin
  if md5(pg_get_functiondef('public.set_tenant_id_default()'::regprocedure)) <> 'b4e6e3919b604fe53f513c3c38639a3a'
     or md5(pg_get_functiondef('public.guard_tenant_write()'::regprocedure)) <> 'ccfee9a62b9df786064e143563861230'
     or to_regprocedure('private.current_tenant_or_null()') is not null then
    raise exception 'ROLLBACK_POST: الرجوع مكتملش';
  end if;
  raise notice 'ROLLBACK PROVCTX: رجعت لنص المنشورة';
end
$post$;
