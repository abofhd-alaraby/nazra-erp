-- ============================================================================
-- W2-02 · بيانات الصلاحيات: قاعدة إفصاح واحدة على كل قارئ
-- ----------------------------------------------------------------------------
-- مراجعة #93 (الدورة الثانية) — الاعتراضات ١ و٣ و٤ و٦:
--   (١) قاعدة إفصاح **واحدة** `private.w2_can_read_permission_data(_target)`
--       وبتتطبّق على **كل** قارئ لبيانات صلاحيات مستخدم (٧ مسارات). القاعدة
--       صلاحية فعلية مش عضوية شركة: المستدعي نفسه · أدمن شركة/منصة ·
--       حامل `users.view`/`permissions.view`. مسار داخلي بهوية خدمة مسموح.
--   (٣) و(٤) التحقق تنفيذي: نداء بهوية مستخدم على هدف غير مصرّح به لازم يترفض.
--   (٦) لقطة تعريف كل كائن قبل استبداله + لقطة منح بالتوقيع الكامل.
-- الآلية: البوابة بتتحقن في **جسم الدالة نفسه** (نفس الكود الحالي، زيادة سطر
-- الفحص في أوله). مفيش إعادة تسمية ولا أغلفة — لأن التسمية بتكسر السياسات
-- المخزّنة اللي بتربط بالـOID (٢٧ سياسة بتستدعي دالة المنع الصريح).
-- حالة الخروج: نجاح = كل التغييرات + البوابة ثابتة في نفس المعاملة؛
--             فشل = ولا تغيير.
-- تراجع: supabase/rollbacks/20261231011000_w2_permission_matrix_caller_check_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;

create table if not exists private.w2_definition_snapshot (
  run_tag     text not null,
  object_name text not null,
  signature   text,
  definition  text,
  primary key (run_tag, object_name)
);
create table if not exists private.w2_acl_snapshot (
  run_tag        text not null,
  object_name    text not null,
  signature      text not null,
  grantee        text not null,
  privilege_type text not null,
  primary key (run_tag, object_name, signature, grantee, privilege_type)
);
-- جداول اللقطات: مصدر التراجع، مفيش دور عميل بيقراها (مراجعة #93، الجزء ٢/٢)
revoke all on private.w2_definition_snapshot from public, anon, authenticated;
revoke all on private.w2_acl_snapshot        from public, anon, authenticated;

-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-02') then
    raise exception 'W2-02: اللقطة موجودة بالفعل في private.w2_definition_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;
-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_acl_snapshot where run_tag = 'W2-02') then
    raise exception 'W2-02: اللقطة موجودة بالفعل في private.w2_acl_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition)
select 'W2-02', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.oid::regprocedure::text in (
  'user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)',
  'count_users_with_sensitive_access()','get_user_limits(uuid)',
  'has_role(uuid,app_role)','is_admin_equivalent_custom_role(uuid,uuid)');

-- (مراجعة #93، البند ٢) الهدف المش موجود بيتسجل صف صريح بـexisted=false،
-- والتحقق بيفشل لو أي هدف من الـ١١ مالوش صف واحد بالظبط.
alter table private.w2_definition_snapshot add column if not exists existed boolean not null default true;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-02', v.sig, v.sig, null, false
from (values ('user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)',
  'count_users_with_sensitive_access()','get_user_limits(uuid)',
  'has_role(uuid,app_role)','is_admin_equivalent_custom_role(uuid,uuid)')) v(sig)
where to_regprocedure('public.' || v.sig) is null;

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot
   where run_tag = 'W2-02'
     and object_name in ('user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)',
  'count_users_with_sensitive_access()','get_user_limits(uuid)',
  'has_role(uuid,app_role)','is_admin_equivalent_custom_role(uuid,uuid)');
  if _n <> 11 then
    raise exception 'W2-02: سجل ناقص — % صف بدل ١١ لهدف الحزمة', _n;
  end if;
end $$;

insert into private.w2_acl_snapshot (run_tag, object_name, signature, grantee, privilege_type)
select 'W2-02', p.oid::regprocedure::text, p.oid::regprocedure::text,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end,
       a.privilege_type
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a on true
where n.nspname = 'public' and p.oid::regprocedure::text in (
  'user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)',
  'count_users_with_sensitive_access()','get_user_limits(uuid)',
  'has_role(uuid,app_role)','is_admin_equivalent_custom_role(uuid,uuid)');

-- ١ب) شركة المستخدم الهدف — **حتمية** (مراجعة #93، اعتراض ٧): `limit 1` بلا ترتيب
--     كان بيدي شركة عشوائية لمستخدم متعدد الشركات، فقرار الإفصاح نفسه بيتغيّر.
--     الترتيب بقى: شركة الطلب لو المستخدم عضو فيها، وإلا أقدم عضوية (تاريخ ثم معرّف).
create or replace function private.w2_user_tenant(_user_id uuid)
returns uuid
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select coalesce(
    (select ur.tenant_id from public.user_roles ur
      where ur.user_id = _user_id and ur.tenant_id = public.get_current_tenant() limit 1),
    (select ur.tenant_id from public.user_roles ur
      where ur.user_id = _user_id order by ur.created_at, ur.tenant_id limit 1));
$function$;
revoke all on function private.w2_user_tenant(uuid) from public, anon, authenticated;

-- ١ب-٢) مشاركة الشركة بين مستخدمين — وجودية (نعم/لا)، مش صف واحد بالحظ
create or replace function private.w2_share_tenant(_a uuid, _b uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select exists (
    select 1 from public.user_roles ra
      join public.user_roles rb on rb.tenant_id = ra.tenant_id
     where ra.user_id = _a and rb.user_id = _b);
$function$;
revoke all on function private.w2_share_tenant(uuid, uuid) from public, anon, authenticated;

-- ١ب-٣) هوية الخدمة **متحقَّقة** (مراجعة #93، الاعتراض الجديد: فرع `auth.uid() is null`
--       كان بيرجّع سماح لأي مستدعٍ بلا هوية). الفشل مغلق: مفيش هوية خدمة متحققة ⇒ رفض.
create or replace function private.w2_service_identity()
returns boolean
language sql
stable
security definer
set search_path to 'pg_catalog'
as $function$
  select coalesce(auth.role(), '') = 'service_role'                       -- مطالبة JWT موقّعة
      or session_user in ('postgres', 'supabase_admin', 'service_role');  -- جلسة صيانة معلنة
$function$;
revoke all on function private.w2_service_identity() from public, anon, authenticated;

-- ١ج) قاعدة مستوى الشركة (تجميعات بلا هدف مستخدم: عدّ أصحاب الصلاحيات الحساسة)
create or replace function private.w2_can_read_tenant_permission_data()
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select case when auth.uid() is null then private.w2_service_identity() else true end
     and ( auth.uid() is null
        or public.is_platform_admin(auth.uid())
        or public.has_role(auth.uid(), 'admin'::public.app_role)
        or public.check_permission_item('users.view')
        or public.check_permission_item('permissions.view') );
$function$;
revoke all on function private.w2_can_read_tenant_permission_data() from public, anon, authenticated;

-- ١) قاعدة الإفصاح الواحدة
create or replace function private.w2_can_read_permission_data(_target uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select case
           when auth.uid() is null then private.w2_service_identity()   -- هوية خدمة متحققة فقط
           when _target is null then private.w2_service_identity()      -- التجميع للخدمة فقط
           when _target = auth.uid() then true                          -- المستخدم نفسه
           when public.is_platform_admin(auth.uid()) then true           -- أدمن منصة
           else private.w2_share_tenant(auth.uid(), _target)             -- نفس الشركة (وجودي)
                and (   public.has_role(auth.uid(), 'admin'::public.app_role)
                     or public.check_permission_item('users.view')
                     or public.check_permission_item('permissions.view') )
         end;
$function$;
revoke all on function private.w2_can_read_permission_data(uuid) from public, anon, authenticated;


-- ٢) البوابة بتتحقن في الأجسام السبعة (+ مسارين إفصاح إضافيين في ٢ب) (نفس الكود، زيادة الفحص في أوله)
CREATE OR REPLACE FUNCTION public.user_permission_matrix(_user_id uuid)
 RETURNS TABLE(section text, action text, role_baseline boolean, section_permission boolean, override_value boolean, effective boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  return query
  select s.section, a.action,
         exists (select 1 from public.role_section_baseline b
                  where b.role = ur.role and b.section = s.section and b.action = a.action) as role_baseline,
         coalesce((select case a.action
                            when 'view' then rsp.can_view when 'create' then rsp.can_create
                            when 'edit' then rsp.can_edit else rsp.can_delete end
                     from public.role_section_permissions rsp
                    where rsp.role_id = ur.custom_role_id and rsp.section = s.section
                    limit 1), false) as section_permission,
         (select case a.action
                   when 'view' then upo.can_view when 'create' then upo.can_create
                   when 'edit' then upo.can_edit else upo.can_delete end
            from public.user_permission_overrides upo
           where upo.user_id = _user_id and upo.section = s.section
             and upo.tenant_id = public.get_current_tenant()
           limit 1) as override_value,
         public.effective_section_permission_full(_user_id, s.section, a.action) as effective
  from public.user_roles ur
  cross join (values
    ('dashboard'),('customers'),('quotations'),('sales_orders'),('invoices'),
    ('products'),('inventory'),('purchase_orders'),('suppliers'),('payments'),
    ('accounting'),('expenses'),('treasury'),('employees'),('attendance'),
    ('tasks'),('reports'),('settings')
  ) as s(section)
  cross join (values ('view'),('create'),('edit'),('delete')) as a(action)
  where ur.user_id = _user_id
    and ur.tenant_id = public.get_current_tenant();
end
$function$;

CREATE OR REPLACE FUNCTION public.compute_permission_matrix(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _is_admin BOOLEAN;
  _custom_role_id UUID;
  _matrix JSONB := '{}'::jsonb;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  -- a user's matrix is his own business, or an admin's
  IF auth.uid() IS NOT NULL
     AND auth.uid() IS DISTINCT FROM _user_id
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  _is_admin := has_role(_user_id, 'admin');
  IF _is_admin THEN
    RETURN jsonb_build_object('is_admin', true, 'sections', '*'::jsonb);
  END IF;

  -- (مراجعة #93، اعتراض ٧) ربط حتمي بشركة الطلب، مش `limit 1` بلا ترتيب
  SELECT custom_role_id INTO _custom_role_id FROM user_roles
   WHERE user_id = _user_id AND tenant_id = public.get_current_tenant()
   ORDER BY created_at, id LIMIT 1;
  IF _custom_role_id IS NULL THEN
    RETURN jsonb_build_object('is_admin', false, 'sections', '{}'::jsonb);
  END IF;

  SELECT jsonb_object_agg(
    section,
    jsonb_build_object(
      'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete
    )
  ) INTO _matrix
  FROM role_section_permissions
  WHERE role_id = _custom_role_id;

  RETURN jsonb_build_object('is_admin', false, 'sections', COALESCE(_matrix, '{}'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public.get_permission_matrix(_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cached JSONB;
  _tenant UUID;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  _tenant := get_current_tenant();
  
  SELECT matrix INTO _cached
  FROM permission_matrix_cache
  WHERE user_id = _user_id AND tenant_id = _tenant AND expires_at > now()
  LIMIT 1;
  
  IF _cached IS NOT NULL THEN RETURN _cached; END IF;
  
  _cached := compute_permission_matrix(_user_id);
  
  INSERT INTO permission_matrix_cache (user_id, tenant_id, matrix, computed_at, expires_at)
  VALUES (_user_id, _tenant, _cached, now(), now() + interval '1 hour')
  ON CONFLICT (user_id, tenant_id) DO UPDATE
  SET matrix = EXCLUDED.matrix, computed_at = EXCLUDED.computed_at, expires_at = EXCLUDED.expires_at;
  
  RETURN _cached;
END;
$function$;

CREATE OR REPLACE FUNCTION public.effective_section_permission_full(_user_id uuid, _section text, _action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_role public.app_role;
  v_custom uuid;
  v_base boolean := false;
  v_section_perm boolean := false;
  v_override boolean;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  -- the admin can never be denied anything inside the tenant
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select role, custom_role_id into v_role, v_custom
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  select exists (
    select 1 from public.role_section_baseline b
     where b.role = v_role and b.section = _section and b.action = lower(_action)
  ) into v_base;

  if v_custom is not null then
    select case lower(_action)
             when 'view' then can_view when 'create' then can_create
             when 'edit' then can_edit else can_delete end
      into v_section_perm
      from public.role_section_permissions
     where role_id = v_custom and section = _section
     limit 1;
  end if;

  select case lower(_action)
           when 'view' then can_view when 'create' then can_create
           when 'edit' then can_edit else can_delete end
    into v_override
    from public.user_permission_overrides
   where user_id = _user_id and section = _section and tenant_id = v_tenant
   limit 1;

  -- an explicit deny wins over everything except the admin
  if v_override is not null and v_override = false then
    return false;
  end if;

  if v_override is true then
    return true;
  end if;

  return coalesce(v_base, false) or coalesce(v_section_perm, false);
end
$function$;

CREATE OR REPLACE FUNCTION public.effective_section_permission(_user_id uuid, _section text, _action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_override boolean;
  v_role_id uuid;
  v_role_perm boolean;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  if _user_id is not null and not public.is_active_member(_user_id) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  v_tenant := public.get_current_tenant();

  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_override
    from public.user_permission_overrides
   where user_id = _user_id and section = _section and tenant_id = v_tenant
   limit 1;

  if v_override is not null then
    return v_override;
  end if;

  select custom_role_id into v_role_id
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role_id is null then
    return false;
  end if;

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_role_perm
    from public.role_section_permissions
   where role_id = v_role_id and section = _section
   limit 1;

  return coalesce(v_role_perm, false);
end
$function$;

CREATE OR REPLACE FUNCTION public.effective_permission_item(_user_id uuid, _item_key text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_user_allowed boolean;
  v_role uuid;
  v_role_allowed boolean;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  -- an admin can never be blocked, whatever overrides exist
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select allowed into v_user_allowed
    from public.user_permission_items
   where user_id = _user_id and item_key = _item_key and tenant_id = v_tenant
   limit 1;

  if v_user_allowed is not null then
    return v_user_allowed;
  end if;

  select custom_role_id into v_role
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  select allowed into v_role_allowed
    from public.role_permission_items
   where role_id = v_role and item_key = _item_key
   limit 1;

  return coalesce(v_role_allowed, false);
end
$function$;

CREATE OR REPLACE FUNCTION public.explicit_section_deny(_user_id uuid, _section text, _action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_flag boolean;
begin
  -- (مراجعة #93، اعتراض ١) `explicit_section_deny` بتتحط **جوّه شرط سياسة**
  -- (`NOT explicit_section_deny(auth.uid(), …)` على products/quotations/sales_orders…)،
  -- فمينفعش ترمي: الاستثناء بيوقف الجملة كلها ويحوّل «صفر صفوف» لخطأ.
  -- الفشل هنا **مغلق في اتجاه المنع**: مش قادر أتحقق من نطاق الهدف ⇒ أرجّع true
  -- (منع صريح) ⇒ `NOT true` = الصف بيتفلتر. الاتجاه التاني كان هيفتح الصف.
  if not private.w2_can_read_permission_data(_user_id) then
    return true;
  end if;

  -- the admin can never be denied anything, inside the tenant
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return false;
  end if;

  v_tenant := public.get_current_tenant();

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_flag
    from public.user_permission_overrides
   where user_id = _user_id
     and section = _section
     and tenant_id = v_tenant
   limit 1;

  -- false = explicit deny, true or null = no deny
  return coalesce(v_flag, false) = false and v_flag is not null;
end
$function$;

-- ٢ب) مسارات إفصاح إضافية (مراجعة #93، اعتراض ١): عدّ أصحاب الصلاحيات + حدود مستخدم
CREATE OR REPLACE FUNCTION public.count_users_with_sensitive_access()
 RETURNS integer
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  -- W2-02 (مراجعة #93): تجميع على مستوى الشركة — نفس قاعدة الإفصاح، بلا هدف مستخدم
  if not private.w2_can_read_tenant_permission_data() then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;
  return (
    with sensitive(section) as (
      values ('payments'), ('accounting'), ('expenses'), ('treasury')
    ),
    users_in_tenant as (
      select distinct ur.user_id from public.user_roles ur where ur.tenant_id = public.get_current_tenant()
    )
    select count(*)::int from users_in_tenant u
     where exists (select 1 from sensitive s where public.effective_section_permission_full(u.user_id, s.section, 'view'))
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- W2-02 (مراجعة #93): القاعدة الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  if v_actor is not null and _user_id is distinct from v_actor
     and not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  order by created_at desc, id limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and (v_tenant is null or tenant_id = v_tenant)
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into v_o_inv, v_o_cred, v_o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  limit 1;
  v_has := found;

  v_eff_inv  := coalesce(v_o_inv,  v_role_inv);
  v_eff_cred := coalesce(v_o_cred, v_role_cred);
  v_eff_disc := coalesce(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,  'blocked', coalesce(v_eff_inv,  -1) = 0),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred, 'blocked', coalesce(v_eff_cred, -1) = 0),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc, 'blocked', coalesce(v_eff_disc, -1) = 0)
  );
end;
$function$;


-- ٢ج) مسارات إفصاح حقيقية باقية (مراجعة #93، الجزء ٢/١): عضوية الأدوار وإعداد صلاحيات الدور
--     القياس قبل الحراسة: صفر سياسة بتنادي has_role بغير auth.uid()؛ وسياسة واحدة
--     بتنادي is_admin_equivalent_custom_role وبتشترط قبلها has_role(auth.uid(),'admin').
create or replace function public.has_role(_user_id uuid, _role public.app_role)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
begin
  -- (مراجعة #93، اعتراض ١) دالة عضوية بتترجع **قرار** لكل صف، مش استثناء:
  -- استثناء جوّه شرط سياسة بيوقف الجملة كلها ويحوّل «صفر صفوف» لخطأ، فتفشل
  -- إدارة مصرّح لها. خارج النطاق = false (رفض)، والرفض الصريح في السياسات نفسها.
  if not private.w2_can_read_permission_data(_user_id) then
    return false;
  end if;
  return exists (
    select 1 from public.user_roles
     where user_id = _user_id and role = _role
       and (public.get_current_tenant() is null or tenant_id = public.get_current_tenant())
  );
end
$function$;

create or replace function public.is_admin_equivalent_custom_role(_role_id uuid, _tenant_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
begin
  -- (مراجعة #93، اعتراض ٨) التفويض مربوط بشركة **الطلب**: أدمن شركة أ ما يقرأش
  -- إعداد دور شركة ب. عبر الشركات = أدمن منصة فقط.
  if not private.w2_can_read_tenant_permission_data()
     or (_tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(auth.uid())) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;
  return exists (
    select 1 from public.role_section_permissions rsp
    join public.custom_roles cr on cr.id = rsp.role_id
     where rsp.role_id = _role_id and cr.tenant_id = _tenant_id
       and rsp.can_delete = true
       and rsp.section in ('users','roles','tenants','accounting','settings')
     limit 1
  );
end
$function$;


-- ٢د) مسار الخدمة لازم يفضل شغال: منح صريح لـservice_role (سحب PUBLIC بيشيله)
do $$
declare _sig text;
begin
  foreach _sig in array array[
    'public.user_permission_matrix(uuid)','public.compute_permission_matrix(uuid)','public.get_permission_matrix(uuid)',
    'public.effective_section_permission_full(uuid,text,text)','public.effective_section_permission(uuid,text,text)',
    'public.effective_permission_item(uuid,text)','public.explicit_section_deny(uuid,text,text)',
    'public.count_users_with_sensitive_access()','public.get_user_limits(uuid)',
    'public.has_role(uuid,public.app_role)','public.is_admin_equivalent_custom_role(uuid,uuid)'
  ] loop
    if to_regprocedure(_sig) is not null then
      execute format('grant execute on function %s to service_role', _sig);
    end if;
  end loop;
end $$;

-- ٣) بوابة: كل قارئ بيمر على القاعدة + لقطات مطابقة + تنفيذ حقيقي
do $$
declare
  _denied int := 0; _allowed int := 0; _n int;
  _u_admin uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  _u_sales uuid := 'aaaaaaaa-0000-0000-0000-000000000002';
  _u_other uuid := 'bbbbbbbb-0000-0000-0000-000000000001';
  _probe text;
  _self uuid; _st text; _msg text; _self_decision boolean;
  _probes text[] := array[
    'select count(*) from public.user_permission_matrix(''%T%'')',
    'select public.compute_permission_matrix(''%T%'')',
    'select public.get_permission_matrix(''%T%'')',
    'select public.effective_section_permission_full(''%T%'',''invoices'',''view'')',
    'select public.effective_section_permission(''%T%'',''invoices'',''view'')',
    'select public.effective_permission_item(''%T%'',''invoices.delete_line'')',
    'select public.get_user_limits(''%T%'')',
    'select public.is_admin_equivalent_custom_role(gen_random_uuid(),''00000000-0000-0000-0000-000000000000'')'
  ];
begin
  _n := (select count(*) from private.w2_definition_snapshot where run_tag = 'W2-02');
  if _n <> 11 then raise exception 'W2-02 فشل التحقق: لقطة التعريف % بدل ١١', _n; end if;
  if (select count(distinct signature) from private.w2_acl_snapshot where run_tag = 'W2-02') <> 11 then
    raise exception 'W2-02 فشل التحقق: لقطة المنح مش ١١ توقيع';
  end if;

  -- (أ-٠) مسار العضوية (مراجعة #93، اعتراض ١): `has_role` بقت **قرار** مش استثناء.
  --     المطلوب هنا قرار رفض صريح (`false`)، مش استثناء — لأن الاستثناء جوّه شرط
  --     سياسة بيوقف الجملة كلها ويحوّل «صفر صفوف» لخطأ.
  begin
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', _u_sales::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    execute format('select public.has_role(%L::uuid, ''admin''::public.app_role)', _u_other::text)
      into _self_decision;
    execute 'reset role';
  exception
    when others then
      execute 'reset role';
      raise exception 'W2-02 فشل التحقق: has_role رمت استثناء على هدف برّه النطاق (%)', sqlerrm;
  end;
  if _self_decision is distinct from false then
    raise exception 'W2-02 فشل التحقق: has_role رجّعت % على هدف برّه النطاق بدل false', _self_decision;
  end if;
  _denied := _denied + 1;

  -- (أ-٠-٢) `explicit_section_deny` نفس القاعدة: قرار منع (`true`) بلا استثناء،
  -- لأنها بتتحط جوّه شرط سياسة على products/quotations/sales_orders…
  begin
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', _u_sales::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    execute format('select public.explicit_section_deny(%L::uuid,''invoices'',''delete'')', _u_other::text)
      into _self_decision;
    execute 'reset role';
  exception
    when others then
      execute 'reset role';
      raise exception 'W2-02 فشل التحقق: explicit_section_deny رمت استثناء على هدف برّه النطاق (%)', sqlerrm;
  end;
  if _self_decision is distinct from true then
    raise exception 'W2-02 فشل التحقق: explicit_section_deny رجّعت % بدل منع صريح (true)', _self_decision;
  end if;
  _denied := _denied + 1;

  -- (أ) كل قارئ: نداء حقيقي بهوية مستخدم عادي على هدف برّه نطاقه ⇒ لازم يترفض
  foreach _probe in array _probes loop
    begin
      execute 'set local role authenticated';
      perform set_config('request.jwt.claim.sub', _u_sales::text, true);
      execute replace(_probe, '%T%', _u_other::text);
      raise exception 'W2-02 فشل التحقق: قارئ ما اترفضش: %', _probe;
    exception
      when others then
        get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
        if _msg like 'W2-02 فشل التحقق%' then raise; end if;
        -- سبب الرفض المتوقع: قاعدة الإفصاح. المسارات اللي بتستدعي تحليل الهوية
        -- بترمي ACCOUNT_INACTIVE على قاعدة مفيها عضو مطابق (نفس 42501، رفض هوية).
        if _st <> '42501' or not (
             _msg like 'PERMISSION_SCOPE_DENIED%'
             or (_msg like 'ACCOUNT_INACTIVE%'
                 and (_probe like '%is_admin_equivalent_custom_role%'
                      or _probe like '%count_users_with_sensitive_access%'))
           ) then
          raise exception 'W2-02 فشل التحقق: رفض بغير السبب المقصود على % (state=%, msg=%)', _probe, _st, _msg;
        end if;
        _denied := _denied + 1;
    end;
    execute 'reset role';
  end loop;

  -- (ب) التجميع على مستوى الشركة: مستخدم عادي ⇒ رفض
  begin
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', _u_sales::text, true);
    perform public.count_users_with_sensitive_access();
    raise exception 'W2-02 فشل التحقق: عدّ أصحاب الصلاحيات ما اترفضش للمستخدم العادي';
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      execute 'reset role';
      if _msg like 'W2-02 فشل التحقق%' then raise; end if;
      if _st <> '42501' or not (_msg like 'PERMISSION_SCOPE_DENIED%' or _msg like 'ACCOUNT_INACTIVE%') then
        raise exception 'W2-02 فشل التحقق: العدّ اترفض بغير السبب المقصود (state=%, msg=%)', _st, _msg;
      end if;
      _denied := _denied + 1;
  end;

  -- (ج) المسار المصرّح به لازم ينجح (تحكم موجب): عضو حقيقي على مصفوفة نفسه.
  --     لو القاعدة فاضية من الأعضاء (بناء جديد) بيتخطّى ويتسجّل، عشان البوابة
  --     ما تفشلش على قاعدة لسه ما اتعملش فيها مستخدمين.
  begin
    select ur.user_id into _self from public.user_roles ur
     where ur.user_id = (select u.id from auth.users u where u.id = ur.user_id limit 1) limit 1;
  exception when others then _self := null;
  end;
  if _self is not null then
    begin
      execute 'set local role authenticated';
      perform set_config('request.jwt.claim.sub', _self::text, true);
      perform count(*) from public.user_permission_matrix(_self);
      _allowed := _allowed + 1;
    exception when others then
      raise exception 'W2-02 فشل التحقق الموجب: المسار المصرّح به ما نجحش (%)', sqlerrm;
    end;
    execute 'reset role';
    raise notice 'W2-02: التحكم الموجب على عضو حقيقي نجح (%)', _self;
  else
    raise notice 'W2-02: مفيش عضو في القاعدة — الموجب على عضو حقيقي مش ممكن هنا';
  end if;

  -- (د) تحكم موجب دائم (مش مشروط ببيانات): مسار الخدمة لازم يرجّع بلا استثناء
  begin
    set local role service_role;
    perform set_config('request.jwt.claim.sub', '', true);
    perform count(*) from public.user_permission_matrix(null);
    reset role;
    _allowed := _allowed + 1;
  exception when others then
    get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
    reset role;
    raise exception 'W2-02 فشل التحكم الموجب (مسار الخدمة): % / %', _st, _msg;
  end;

  if _denied < 11 then
    raise exception 'W2-02 فشل التحقق: رفض % من ١١ مسار', _denied;
  end if;
  if _allowed < 1 then
    raise exception 'W2-02 فشل التحقق الموجب: مفيش تحكم موجب اتنفّذ';
  end if;
  raise notice 'W2-02: ١١ مسار مرفوض · المسار المصرّح به نجح';
end $$;

commit;
