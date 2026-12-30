-- =====================================================================
-- H03 rollback — إرجاع قاعدة المنصة لحالة ما قبل الجلسة
-- الترتيب آمن: الأول بنشيل كائنات H03، وبعدها نرجّع الدوال اللي اتغيّرت
-- بنسخها اللي كانت في الريبو قبل H03 (نفس نص التعريف الأصلي).
-- مفيش أي صف بيانات بيتحذف، وأرشفة الشركات بتتفك (archived_at بيتشال).
-- =====================================================================

-- ملاحظة: سياسات 20261230055000 (H03C) **مش بترجع** هنا. الإرجاع كان هيرجّع
-- الشكل القديم اللي بيستعلم من platform_admins جوه سياسة عليه = لفة لا نهائية.
-- سيبها زي ما هي.

-- =====================================================================
-- حراسة التبعيات — بترفض التنفيذ بدل ما تسيب حالة مكسورة
-- =====================================================================
begin;

do $guard$
begin
  -- 0) H03d لسه مركّبة: دوالها بتعتمد على is_platform_owner، فالرجوع بيرفض
  --    برسالة واضحة بدل خطأ تبعية غامض. الترتيب: H03d ← H03c ← H03b ← H03 ← H02.
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = 'platform_set_admin') then
    raise exception 'ROLLBACK_BLOCKED: H03d لسه مركّبة وبتعتمد على is_platform_owner. رجّع H03d الأول.';
  end if;

  -- 1) H02 لسه مركّبة: دوالها بتنادي public.is_platform_owner اللي الملف ده
  --    بيشيلها. الرجوع لازم يكون بالترتيب: H03c ← H03b ← H03 ← H02.
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = 'platform_provision_tenant_for_owner') then
    raise exception 'ROLLBACK_BLOCKED: H02 لسه مركّبة وبتعتمد على is_platform_owner. رجّع H02 الأول.';
  end if;

  -- 2) دليل قائم: الرجوع ده ما بيمسحش دليل.
  --    أعمدة platform_audit_logs.tenant_id/session_id وtenants.archived_at
  --    **بتفضل مكانها** بعد الرجوع. بقاء الصفوف مش معناه بقاء دليلها، وإسقاط
  --    العمود بيفقد الربط بين الشركة والجلسة والحركة — فالعمود جزء من الدليل.
  --    الرجوع بيمتنع بس لو فيه شركة مؤرشفة فعليًا، لأن معناها إن أرشفة شغالة
  --    هتفضل شغالة بعد ما الدوال اللي بتفكها تتشال.
  if exists (select 1 from public.tenants t where t.archived_at is not null) then
    raise exception 'ROLLBACK_BLOCKED: فيه شركة مؤرشفة. الرجوع بيشيل platform_restore_tenant، فالشركة هتفضل مقفولة بلا مسار إرجاع. رجّع الشركات الأول.';
  end if;

  -- 3) صفوف جلسة قائمة: الجدول ما بيتشالش وهو فيه صفوف.
  if exists (select 1 from public.platform_tenant_sessions) then
    raise exception 'ROLLBACK_BLOCKED: فيه صفوف جلسة منصة قائمة — سجّل الخروج أو نضّفها الأول، الجدول ما بيتشالش وعليه بيانات.';
  end if;
end $guard$;

-- 1) كائنات H03
drop function if exists public.platform_archive_tenant(uuid, text);
drop function if exists public.platform_tenant_archive_preview(uuid);
drop function if exists public.platform_tenant_row_counts(uuid);
drop function if exists public.platform_update_tenant(uuid, text, text, int);
drop function if exists public.platform_restore_tenant(uuid);
drop function if exists public.platform_leave_tenant();
drop function if exists public.platform_enter_tenant(uuid);
drop function if exists public.platform_acting_session();
drop function if exists public.platform_acting_tenant();
drop function if exists public.is_platform_owner(uuid);
drop table if exists public.platform_tenant_sessions;

-- أعمدة الدليل بتفضل: tenants.archived_at · platform_audit_logs.tenant_id · session_id.
-- الفهارس بتتشال لأن الدوال اللي بتستخدمها اتشالت، والعمود نفسه بيفضل.
drop index if exists public.idx_tenants_archived_at;

comment on column public.tenants.archived_at is
  'دليل أرشفة بيفضل بعد رجوع H03. مفيش دالة H03 بتقراه بعد الرجوع، والصفوف كلها زي ما هي.';
comment on column public.platform_audit_logs.tenant_id is
  'دليل ربط الحركة بالشركة — بيفضل بعد رجوع H03 (إسقاطه بيفقد السياق).';
comment on column public.platform_audit_logs.session_id is
  'دليل ربط الحركة بجلسة مالك المنصة — بيفضل بعد رجوع H03.';

-- 2) get_current_tenant — النسخة السابقة (20261204150000)
create or replace function public.get_current_tenant()
returns uuid
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_tenant uuid;
begin
  if auth.uid() is not null and not public.is_active_member(auth.uid()) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  select ut.tenant_id into v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true
  limit 1;

  return v_tenant;
end
$function$;

-- 3) has_role — النسخة السابقة (20260424193242)
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = public.get_current_tenant()
  );
$$;

-- 4) has_any_role — النسخة السابقة (20261204260000)
create or replace function public.has_any_role(_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $f$
  select exists (select 1 from public.user_roles where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid()))
$f$;

-- 5) check_financial_limit — النسخة السابقة (20261228174500_h03b_limits_wired)
create or replace function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _enforcement text;
  _override_amount numeric;
  _o_inv numeric; _o_cred numeric; _o_disc numeric; _o_susp timestamptz;
  _norm text;
begin
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  elsif _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: %', _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end,
      coalesce(limit_enforcement ->> _norm, 'db')
    into _role_value, _enforcement
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  if _enforcement = 'off' then
    return true;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;
  end if;
  return _amount <= _max_value;
end;
$fn$;

create or replace function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare _tenant uuid;
begin
  _tenant := public.get_current_tenant();
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: no tenant in session' using errcode = '22023';
  end if;
  return public.check_financial_limit(_user_id, _tenant, _limit_type, _value);
end;
$fn$;

-- 6) platform_tenants_overview — النسخة السابقة (H01، بدون archived_at)
drop function if exists public.platform_tenants_overview();

create or replace function public.platform_tenants_overview()
returns table (
  id uuid, name text, slug text, is_active boolean,
  subscription_status text, effective_state text,
  trial_ends_at timestamptz, paid_until timestamptz,
  user_count bigint, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  return query
  select t.id, t.name, t.slug, coalesce(t.is_active, true),
         t.subscription_status, public.tenant_subscription_state(t.id),
         t.trial_ends_at, t.paid_until,
         (select count(*) from public.user_tenants ut where ut.tenant_id = t.id),
         t.created_at
    from public.tenants t
   order by t.created_at desc;
end
$fn$;

revoke all on function public.platform_tenants_overview() from public, anon;
grant execute on function public.platform_tenants_overview() to authenticated;

commit;
