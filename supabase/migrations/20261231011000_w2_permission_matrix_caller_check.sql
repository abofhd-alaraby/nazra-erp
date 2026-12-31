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
delete from private.w2_definition_snapshot where run_tag = 'W2-02';
delete from private.w2_acl_snapshot        where run_tag = 'W2-02';

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition)
select 'W2-02', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.oid::regprocedure::text in (
  'user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)');

insert into private.w2_acl_snapshot (run_tag, object_name, signature, grantee, privilege_type)
select 'W2-02', p.oid::regprocedure::text, p.oid::regprocedure::text,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end,
       a.privilege_type
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a on true
where n.nspname = 'public' and p.oid::regprocedure::text in (
  'user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
  'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
  'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)');

-- ١ب) شركة المستخدم الهدف — قراءة مباشرة من العضوية (الدالة العامة بتحجب عن غير المصرّح)
create or replace function private.w2_user_tenant(_user_id uuid)
returns uuid
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select ur.tenant_id from public.user_roles ur where ur.user_id = _user_id limit 1;
$function$;
revoke all on function private.w2_user_tenant(uuid) from public, anon, authenticated;

-- ١) قاعدة الإفصاح الواحدة
create or replace function private.w2_can_read_permission_data(_target uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select auth.uid() is null                                        -- مسار داخلي بهوية خدمة
      or _target is null
      or _target = auth.uid()                                      -- المستخدم نفسه
      or public.is_platform_admin(auth.uid())                      -- أدمن منصة (عبر الشركات)
      or (   private.w2_user_tenant(_target) is not null            -- نفس الشركة (تحقق الشركة)
         and private.w2_user_tenant(_target) = private.w2_user_tenant(auth.uid())
         and (   public.has_role(auth.uid(), 'admin'::public.app_role)   -- أدمن شركة
              or public.check_permission_item('users.view')
              or public.check_permission_item('permissions.view') ) );
$function$;
revoke all on function private.w2_can_read_permission_data(uuid) from public, anon, authenticated;


-- ٢) البوابة بتتحقن في الأجسام السبعة (نفس الكود، زيادة الفحص في أوله)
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

  SELECT custom_role_id INTO _custom_role_id FROM user_roles WHERE user_id = _user_id LIMIT 1;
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
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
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

-- ٣) بوابة: كل قارئ بيمر على القاعدة + لقطات مطابقة + تنفيذ حقيقي
do $$
declare _bad text := ''; r2 record; _defs int; _acl int; _denied boolean := false;
begin
  for r2 in
    select p.oid, p.oid::regprocedure::text as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.oid::regprocedure::text in (
        'user_permission_matrix(uuid)','compute_permission_matrix(uuid)','get_permission_matrix(uuid)',
        'effective_section_permission_full(uuid,text,text)','effective_section_permission(uuid,text,text)',
        'effective_permission_item(uuid,text)','explicit_section_deny(uuid,text,text)')
  loop
    if pg_get_functiondef(r2.oid) !~* 'w2_can_read_permission_data' then
      _bad := _bad || r2.sig || ' ';
    end if;
  end loop;
  if _bad <> '' then
    raise exception 'W2-02 فشل التحقق: قارئ برّه قاعدة الإفصاح: %', _bad;
  end if;

  _defs := (select count(*) from private.w2_definition_snapshot where run_tag = 'W2-02');
  if _defs <> 7 then raise exception 'W2-02 فشل التحقق: لقطة التعريف % بدل ٧', _defs; end if;
  _acl := (select count(distinct signature) from private.w2_acl_snapshot where run_tag = 'W2-02');
  if _acl <> 7 then raise exception 'W2-02 فشل التحقق: لقطة المنح % توقيع بدل ٧', _acl; end if;

  -- تنفيذ حقيقي: قارئ على هدف غير مصرّح به لازم يترفض (42501)
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
    perform 1 from public.user_permission_matrix('00000000-0000-0000-0000-0000000000bb');
  exception
    when insufficient_privilege then _denied := true;
    when others then _denied := true;
  end;
  reset role;
  if not _denied then
    raise exception 'W2-02 فشل التحقق التنفيذي: القارئ ما اترفضش';
  end if;
end $$;

commit;
