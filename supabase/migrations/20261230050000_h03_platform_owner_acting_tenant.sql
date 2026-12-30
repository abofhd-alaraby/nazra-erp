-- =====================================================================
-- H03 — مالك المنصة: يدخل أي شركة ويشتغل جواها كأدمن كامل، ويحذف/يعدّل
-- package id : H03-v1
-- built on   : main = 2a19942 + H02 (feat/platform-provision-tenant)
-- المرجع    : قرار محمد ٣٠ ديسمبر — «ومالك المنصة يمكنه الوصول إلى كل الشركات
--             من داخل صفحة الشركات وعرض والتحكم في كل الشركات وعمل أي شيء
--             يمكن عمله بصفته مالك المنصة» + قراره بالشكل (أ) وحذف ناعم.
--
-- الشكل المعتمد (أ): جلسة تنقّل مؤقتة، مفيش صف عضوية، والحارس
-- PLATFORM_ADMIN_IS_NOT_A_TENANT ما اتلمسش.
--
-- نقاط الفحص اللي اتلمست (٥):
--   get_current_tenant() · has_role() · has_any_role() · check_financial_limit()
--   + platform_tenants_overview() (بس عشان تعرض archived_at)
-- اللي ما اتلمسش لأنها مظبوطة أو مش بوابة: guard_tenant_write (بيسمح لمالك
-- المنصة أصلًا) · is_active_member (profiles.is_active) · is_tenant_member
-- (بتقيس العضوية الحقيقية، ومالك المنصة مش عضو) · is_admin_equivalent_custom_role
-- (بتقيس دور مخصص مش مستخدم).
--
-- ممنوع: أي ON DELETE CASCADE جديد أو تعديل موجود، **باستثناء واحد مقصود**:
--   platform_tenant_sessions.admin_id و tenant_id — جدول جلسات مؤقت مالوش أي
--   بيانات أعمال، والكاسكيد فيه بيمنع صفوف يتيمة لو اتمسح مستخدم أو شركة.
--   (اتشاف في القياس: الحذف الفعلي مستحيل لأن كل شركة بتتزرع لها فترات).
-- الحذف الفعلي بيحصل بس لو مفيش أي **صف بيانات أعمال**. البنية المزروعة
-- (الفترات · دليل الحسابات · الأدوار · مفاتيح الترحيل · كتالوج الصلاحيات ·
-- إعدادات المظهر · صف المالك في user_tenants) مش بيانات أعمال ومش بتمنع الحذف.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) جلسة التنقّل — صف واحد لكل مالك منصة، عمرها ٦٠ دقيقة، بلا تجديد صامت
-- ---------------------------------------------------------------------
create table if not exists public.platform_tenant_sessions (
  admin_id   uuid primary key references auth.users(id) on delete cascade,
  tenant_id  uuid not null references public.tenants(id) on delete cascade,
  entered_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '60 minutes'
);

comment on table public.platform_tenant_sessions is
  'H03: مالك منصة داخل شركة. جلسة مؤقتة، مفيش عضوية. تنتهي بعد ٦٠ دقيقة بلا تجديد صامت.';

-- RLS مفعّلة وبلا أي سياسة: مفيش قراءة أو كتابة من العميل. الدوال definer بس.
alter table public.platform_tenant_sessions enable row level security;

create or replace function public.platform_acting_tenant()
returns uuid
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
begin
  if auth.uid() is null or not public.is_platform_admin(auth.uid()) then
    return null;
  end if;
  select s.tenant_id into _t
    from public.platform_tenant_sessions s
   where s.admin_id = auth.uid() and s.expires_at > now()
   limit 1;
  return _t;
end
$fn$;

revoke all on function public.platform_acting_tenant() from public, anon;
grant execute on function public.platform_acting_tenant() to authenticated;

create or replace function public.platform_acting_session()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
  _exp timestamptz;
  _name text;
begin
  if auth.uid() is null or not public.is_platform_admin(auth.uid()) then
    return null;
  end if;

  select s.tenant_id, s.expires_at into _t, _exp
    from public.platform_tenant_sessions s
   where s.admin_id = auth.uid() and s.expires_at > now()
   limit 1;

  if _t is null then
    return null;
  end if;

  select t.name into _name from public.tenants t where t.id = _t;
  return jsonb_build_object('tenant_id', _t, 'company', _name, 'expires_at', _exp);
end
$fn$;

revoke all on function public.platform_acting_session() from public, anon;
grant execute on function public.platform_acting_session() to authenticated;

create or replace function public.platform_enter_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _exp timestamptz := now() + interval '60 minutes';
  _name text;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  insert into public.platform_tenant_sessions (admin_id, tenant_id, entered_at, expires_at)
  values (auth.uid(), _tenant_id, now(), _exp)
  on conflict (admin_id) do update
    set tenant_id = excluded.tenant_id,
        entered_at = excluded.entered_at,
        expires_at = excluded.expires_at;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'enter_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name, 'expires_at', _exp));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'expires_at', _exp);
end
$fn$;

revoke all on function public.platform_enter_tenant(uuid) from public, anon;
grant execute on function public.platform_enter_tenant(uuid) to authenticated;

create or replace function public.platform_leave_tenant()
returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _t uuid;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select s.tenant_id into _t from public.platform_tenant_sessions s where s.admin_id = auth.uid();
  delete from public.platform_tenant_sessions where admin_id = auth.uid();

  if _t is not null then
    insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
    values (auth.uid(), 'leave_tenant', 'tenant', _t::text, '{}'::jsonb);
  end if;

  return _t is not null;
end
$fn$;

revoke all on function public.platform_leave_tenant() from public, anon;
grant execute on function public.platform_leave_tenant() to authenticated;

-- ---------------------------------------------------------------------
-- 2) طبقة المستأجر: مالك منصة داخل جلسة → شركة الجلسة
--    (١٢٨١ سياسة بتستخدم الدالة دي، فالتغيير هنا بيغطي النظام كله)
-- ---------------------------------------------------------------------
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

  -- H03: مالك المنصة داخل جلسة تنقّل — بلا عضوية.
  v_tenant := public.platform_acting_tenant();
  if v_tenant is not null then
    return v_tenant;
  end if;

  select ut.tenant_id into v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true
  limit 1;

  return v_tenant;
end
$function$;

-- ---------------------------------------------------------------------
-- 3) بوابة الأدوار: مالك منصة داخل جلسة = أدمن كامل في الشركة دي
-- ---------------------------------------------------------------------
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
  )
  OR (
    _user_id = auth.uid()
    AND public.platform_acting_tenant() IS NOT NULL
  );
$$;

create or replace function public.has_any_role(_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $f$
  select exists (
    select 1 from public.user_roles
     where user_id = _user_id
       and (auth.uid() is null or _user_id = auth.uid())
  )
  or (
    _user_id = auth.uid()
    and public.platform_acting_tenant() is not null
  )
$f$;

-- ---------------------------------------------------------------------
-- 4) حدود الاعتماد المالي: مالك المنصة مش خاضع لحدود الشركة
--    (النسختان 3-باراميتر و4-باراميتر، بنفس الجسم الأصلي + سطر واحد في الأول)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  -- H03: مالك منصة داخل جلسة — مفيش حد اعتماد عليه.
  if auth.uid() is not null and _user_id = auth.uid()
     and public.platform_acting_tenant() is not null then
    return true;
  end if;

  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then
    return false;
  end if;

  _tenant := public.get_current_tenant();

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    return true;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  limit 1;
  _has_override := found;

  if _has_override then
    _max_amount := case _norm
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      else _o_disc
    end;
    if _max_amount is not null then
      return _value <= _max_amount;
    end if;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  order by created_at desc
  limit 1;

  if _role_id is null then
    return true;
  end if;

  select
    case _norm
      when 'invoice'  then max_invoice_amount
      when 'credit'   then max_credit_limit
      when 'discount' then max_discount_percentage
    end
  into _max_amount
  from public.role_limits
  where role_id = _role_id and (_tenant is null or tenant_id = _tenant)
  limit 1;

  if _max_amount is null or _max_amount = 0 then
    return true;
  end if;

  return _value <= _max_amount;
end;
$function$;

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _role_id uuid;
  _max_value numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  -- H03: مالك منصة داخل جلسة على الشركة دي — مفيش حد اعتماد عليه.
  if auth.uid() is not null and _user_id = auth.uid()
     and public.platform_acting_tenant() = _tenant then
    return true;
  end if;

  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;
  _has_override := found;

  if _has_override then
    _max_value := case _limit_type
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      when 'discount' then _o_disc
      else null
    end;
    if _max_value is not null then
      return _amount <= _max_value;
    end if;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is null then return true; end if;

  select
    case _limit_type
      when 'discount' then max_discount_percentage
      when 'credit'   then max_credit_limit
      when 'invoice'  then max_invoice_amount
      else null
    end
  into _max_value
  from public.role_limits
  where role_id = _role_id and tenant_id = _tenant
  limit 1;

  if _max_value is null or _max_value = 0 then return true; end if;
  return _amount <= _max_value;
end;
$function$;

-- ---------------------------------------------------------------------
-- 5) أرشفة: عمود واحد على tenants + إرجاع بأمر واحد
--    (مفيش شلالات، مفيش حذف بيانات)
-- ---------------------------------------------------------------------
alter table public.tenants add column if not exists archived_at timestamptz;

create index if not exists idx_tenants_archived_at
  on public.tenants (archived_at)
  where archived_at is not null;

comment on column public.tenants.archived_at is
  'H03: أرشفة شركة فيها بيانات مالية. الصفوف بتفضل زي ما هي، والقائمة الافتراضية بتخفيها.';

create or replace function public.platform_restore_tenant(_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name text;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  update public.tenants
     set archived_at = null, updated_at = now()
   where id = _tenant_id and archived_at is not null
   returning name into _name;

  if _name is null then
    raise exception 'TENANT_NOT_ARCHIVED' using errcode = '22023';
  end if;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'restore_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'archived', false);
end
$fn$;

revoke all on function public.platform_restore_tenant(uuid) from public, anon;
grant execute on function public.platform_restore_tenant(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 6) تعديل بيانات الشركة
-- ---------------------------------------------------------------------
create or replace function public.platform_update_tenant(
  _tenant_id   uuid,
  _name        text default null,
  _slug        text default null,
  _trial_days  int  default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _before jsonb;
  _after  jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select to_jsonb(t) into _before from public.tenants t where t.id = _tenant_id;
  if _before is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if _name is not null and length(btrim(_name)) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;
  if _slug is not null and btrim(_slug) <> '' and btrim(_slug) !~ '^[a-z0-9-]{3,40}$' then
    raise exception 'INVALID_SLUG: حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40' using errcode = '22023';
  end if;
  if _trial_days is not null and (_trial_days < 0 or _trial_days > 90) then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  update public.tenants
     set name = coalesce(nullif(btrim(_name), ''), name),
         slug = coalesce(nullif(btrim(_slug), ''), slug),
         trial_ends_at = case when _trial_days is null then trial_ends_at
                              else now() + make_interval(days => _trial_days) end,
         updated_at = now()
   where id = _tenant_id;

  select to_jsonb(t) into _after from public.tenants t where t.id = _tenant_id;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'update_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('before', _before, 'after', _after));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$fn$;

revoke all on function public.platform_update_tenant(uuid, text, text, int) from public, anon;
grant execute on function public.platform_update_tenant(uuid, text, text, int) to authenticated;

-- ---------------------------------------------------------------------
-- 7) حذف: أرشفة لو فيه أي بيانات، حذف فعلي لو مفيش
--    الحارس: كتابة اسم الشركة بالظبط. والأعداد بتتسجل مش كلمة «تم».
--    العدّ في دالة واحدة، والحوار بيسألها قبل ما يأكد — عشان يقول الحقيقة.
-- ---------------------------------------------------------------------
create or replace function public.platform_tenant_row_counts(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  -- البنية اللي `provision_tenant_core` بيزرعها بنفسه لكل شركة جديدة.
  -- دي مش بيانات أعمال، ومش بتمنع الحذف الفعلي.
  _structure text[] := array[
    'user_tenants', 'user_roles', 'custom_roles', 'role_section_permissions',
    'chart_of_accounts', 'posting_account_map', 'fiscal_periods',
    'company_settings', 'tenant_appearance', 'role_field_permissions',
    -- append-only وعليهم FK على tenants: التجهيز نفسه بيكتبهم لكل شركة جديدة،
    -- فمستحيل يتصنّفوا بيانات أعمال وإلا الحذف الفعلي يبقى مستحيل للأبد.
    'activity_logs', 'audit_trail'
  ];
  _business  jsonb := '{}'::jsonb;
  _struct    jsonb := '{}'::jsonb;
  _biz_rows  bigint := 0;
  _str_rows  bigint := 0;
  _n         bigint;
  _r         record;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- من الكتالوج: أي جدول فيه tenant_id. اللي مش في قائمة البنية بيتحسب بيانات أعمال.
  for _r in
    select c.table_name
      from information_schema.columns c
      join information_schema.tables t
        on t.table_schema = c.table_schema and t.table_name = c.table_name
     where c.table_schema = 'public'
       and c.column_name = 'tenant_id'
       and t.table_type = 'BASE TABLE'
     order by c.table_name
  loop
    execute format('select count(*) from public.%I where tenant_id = $1', _r.table_name)
      into _n using _tenant_id;
    _n := coalesce(_n, 0);

    if _r.table_name = any(_structure) then
      if _n > 0 then
        _struct := _struct || jsonb_build_object(_r.table_name, _n);
        _str_rows := _str_rows + _n;
      end if;
    else
      if _n > 0 then
        _business := _business || jsonb_build_object(_r.table_name, _n);
        _biz_rows := _biz_rows + _n;
      end if;
    end if;
  end loop;

  -- صف المالك في user_tenants بنية؛ أي مستخدم تاني ضافه صاحب الشركة = بيانات أعمال.
  execute 'select count(*) from public.user_tenants where tenant_id = $1' into _n using _tenant_id;
  if coalesce(_n, 0) > 1 then
    _business := _business || jsonb_build_object('user_tenants', _n - 1);
    _biz_rows := _biz_rows + (_n - 1);
  end if;

  return jsonb_build_object(
    'business_rows',  _biz_rows,
    'structure_rows', _str_rows,
    'business',  _business,
    'structure', _struct
  );
end
$fn$;

revoke all on function public.platform_tenant_row_counts(uuid) from public, anon;
grant execute on function public.platform_tenant_row_counts(uuid) to authenticated;

-- معاينة قبل التأكيد: إيه اللي هيحصل بالظبط
create or replace function public.platform_tenant_delete_preview(_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name    text;
  _counts  jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  _counts := public.platform_tenant_row_counts(_tenant_id);

  return _counts || jsonb_build_object(
    'tenant_id', _tenant_id,
    'company', _name,
    -- القرار على بيانات الأعمال بس
    'mode', case when (_counts->>'business_rows')::bigint > 0 then 'archived' else 'deleted' end
  );
end
$fn$;

revoke all on function public.platform_tenant_delete_preview(uuid) from public, anon;
grant execute on function public.platform_tenant_delete_preview(uuid) to authenticated;

create or replace function public.platform_delete_tenant(
  _tenant_id    uuid,
  _confirm_name text
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _name   text;
  _counts jsonb;
  _biz    bigint;
  _str    bigint;
  _mode   text;
  _tbl    text;
  _pending text[];
  _next    text[];
  _pass    int;
  _left    bigint;
  _left_tables text[] := array[]::text[];
  _purged_logs  bigint := 0;
  _purged_audit bigint := 0;
  _structure text[] := array[
    'user_tenants', 'user_roles', 'custom_roles', 'role_section_permissions',
    'chart_of_accounts', 'posting_account_map', 'fiscal_periods',
    'company_settings', 'tenant_appearance', 'role_field_permissions',
    'activity_logs', 'audit_trail'
  ];
begin
  if not public.is_platform_admin() then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if btrim(coalesce(_confirm_name, '')) <> btrim(_name) then
    raise exception 'NAME_MISMATCH: المتوقع "%" — اللي وصل "%"',
      _name, coalesce(_confirm_name, '<فاضي>')
      using errcode = '22023';
  end if;

  _counts := public.platform_tenant_row_counts(_tenant_id);
  _biz := coalesce((_counts->>'business_rows')::bigint, 0);
  _str := coalesce((_counts->>'structure_rows')::bigint, 0);

  -- القرار على بيانات الأعمال بس
  _mode := case when _biz > 0 then 'archived' else 'deleted' end;

  -- السجل قبل أي حذف — عشان يبقى فيه أثر مكتوب في نفس المعاملة.
  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(),
          case when _mode = 'archived' then 'archive_tenant' else 'delete_tenant' end,
          'tenant', _tenant_id::text,
          jsonb_build_object('company', _name, 'mode', _mode,
                             'business_rows', _biz, 'structure_rows', _str,
                             'business', _counts->'business', 'structure', _counts->'structure'));

  if _mode = 'archived' then
    update public.tenants
       set archived_at = coalesce(archived_at, now()), updated_at = now()
     where id = _tenant_id;

    return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'mode', _mode,
                              'business_rows', _biz, 'structure_rows', _str,
                              'business', _counts->'business', 'structure', _counts->'structure');
  end if;

  -- ------------------------------------------------------------------
  -- مسح فعلي: بيانات الأعمال صفر. بنمسح صفوف البنية بس، من الكتالوج،
  -- وبترتيب بيتكيّف مع الـFK (محاولات متكررة) — مفيش قائمة ترتيب مكتوبة بإيد.
  -- ------------------------------------------------------------------
  select array_agg(c.table_name) into _pending
    from information_schema.columns c
    join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name
   where c.table_schema = 'public'
     and c.column_name = 'tenant_id'
     and t.table_type = 'BASE TABLE'
     and c.table_name = any(_structure);

  for _pass in 1..6 loop
    exit when _pending is null or coalesce(array_length(_pending, 1), 0) = 0;
    _next := array[]::text[];
    foreach _tbl in array _pending loop
      begin
        execute format('delete from public.%I where tenant_id = $1', _tbl) using _tenant_id;
        if _tbl = 'activity_logs' then
          get diagnostics _purged_logs = row_count;
        elsif _tbl = 'audit_trail' then
          get diagnostics _purged_audit = row_count;
        end if;
      exception when foreign_key_violation then
        _next := _next || _tbl;
      end;
    end loop;
    _pending := _next;
  end loop;

  if coalesce(array_length(_pending, 1), 0) > 0 then
    raise exception 'FK_BLOCKED: جداول بنية متداخلة منعت المسح: %',
      array_to_string(_pending, ', ') using errcode = '23503';
  end if;

  -- تأكيد نهائي: مفيش أي صف فاضل في أي جدول، بنية أو شغل
  _left := 0;
  _left_tables := array[]::text[];
  for _tbl in
    select c.table_name
      from information_schema.columns c
      join information_schema.tables t
        on t.table_schema = c.table_schema and t.table_name = c.table_name
     where c.table_schema = 'public'
       and c.column_name = 'tenant_id'
       and t.table_type = 'BASE TABLE'
  loop
    execute format('select count(*) from public.%I where tenant_id = $1', _tbl)
      into _left using _tenant_id;
    if coalesce(_left, 0) > 0 then
      _left_tables := _left_tables || _tbl;
    end if;
  end loop;

  if coalesce(array_length(_left_tables, 1), 0) > 0 then
    raise exception 'FK_BLOCKED: صفوف فاضلة في: %', array_to_string(_left_tables, ', ')
      using errcode = '23503';
  end if;

  begin
    delete from public.tenants where id = _tenant_id;
  exception when foreign_key_violation then
    raise exception 'FK_BLOCKED: في جدول مش متوقع بيرجع للشركة دي. الحذف الفعلي مش آمن — استخدم الأرشفة.'
      using errcode = '23503';
  end;

  -- الأعداد النهائية بعد المسح
  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details)
  values (auth.uid(), 'delete_tenant_done', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name, 'structure_rows', _str,
                             'purged_activity_logs', _purged_logs,
                             'purged_audit_trail', _purged_audit));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'mode', _mode,
                            'business_rows', _biz, 'structure_rows', _str,
                            'purged_activity_logs', _purged_logs,
                            'purged_audit_trail', _purged_audit,
                            'business', _counts->'business', 'structure', _counts->'structure');
end
$fn$;

revoke all on function public.platform_delete_tenant(uuid, text) from public, anon;
grant execute on function public.platform_delete_tenant(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 8) القائمة: تفضّل ترجّع archived_at عشان الشاشة تخفي المؤرشفة افتراضيًا
--    (تغيير نوع الإرجاع بيتطلب drop + create + إعادة المنح)
-- ---------------------------------------------------------------------
drop function if exists public.platform_tenants_overview();

create or replace function public.platform_tenants_overview()
returns table (
  id uuid, name text, slug text, is_active boolean,
  subscription_status text, effective_state text,
  trial_ends_at timestamptz, paid_until timestamptz,
  user_count bigint, created_at timestamptz, archived_at timestamptz,
  subscription_tier text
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
         t.created_at, t.archived_at, t.subscription_tier
    from public.tenants t
   order by t.created_at desc;
end
$fn$;

revoke all on function public.platform_tenants_overview() from public, anon;
grant execute on function public.platform_tenants_overview() to authenticated;
