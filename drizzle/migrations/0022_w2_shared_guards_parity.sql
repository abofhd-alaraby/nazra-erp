-- ============================================================================
-- W2 · مرآة الحراسة المشتركة في مسار drizzle (مراجعة #93، اعتراض ١٥)
-- ----------------------------------------------------------------------------
-- العيب: المسارين (الترحيل المعتمد × drizzle) كانوا بيدّوا ضمانات مختلفة — مسار
-- الترحيل بيغطي سبعة قرّاء وبيحرّس سؤال العضوية، ومسار drizzle بيغطي قارئ واحد
-- وما بيحرّسش العضوية. النتيجة: الحالة النهائية بتعتمد على **ترتيب التطبيق**.
-- الإصلاح: تعريف واحد مشترك، منسوخ بالحرف من ترحيل الموجة ٢، وبيتطبّق في المسارين.
-- البوابة: scripts/w2-path-parity.sh — بتقارن آخر تعريف لكل كائن في المسارين
-- وتفشل على أي فرق. الملف ده **مولَّد**: أي تعديل يتعمل في المصدرين مع بعض.
-- ============================================================================

create schema if not exists private;

-- private.w2_can_read_permission_data (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- private.w2_can_read_tenant_permission_data (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- private.w2_user_tenant (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- private.w2_share_tenant (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- private.w2_service_identity (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- private.w2_role_row_writable (من supabase/migrations/20261231018000_w2_membership_predicate_deny_coverage.sql)
create or replace function private.w2_role_row_writable(_target uuid, _tenant uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select _tenant is not null
     and _target is not null
     and _tenant = public.get_current_tenant()
     and exists (select 1 from public.user_roles m
                  where m.user_id = _target and m.tenant_id = _tenant)
     and not exists (select 1 from public.user_roles m
                      where m.user_id = _target and m.tenant_id = _tenant
                        and m.role = 'admin'::public.app_role);
$function$;

-- private.w2_is_admin_equivalent_role (من supabase/migrations/20261231019000_w2_explicit_chain_end.sql)
create or replace function private.w2_is_admin_equivalent_role(_role_id uuid, _tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select case
    when _role_id is null then false
    when _tenant_id is null then true                       -- مش قادر أتحقق ⇒ منع
    when not exists (select 1 from public.custom_roles cr
                      where cr.id = _role_id and cr.tenant_id = _tenant_id) then true  -- دور شركة تانية ⇒ منع
    else exists (select 1 from public.role_section_permissions rsp
                   join public.custom_roles cr on cr.id = rsp.role_id
                  where rsp.role_id = _role_id and cr.tenant_id = _tenant_id
                    and rsp.can_delete = true
                    and rsp.section in ('users','roles','tenants','accounting','settings'))
  end;
$function$;

-- public.has_role (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- public.is_admin_equivalent_custom_role (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

-- public.explicit_section_deny (من supabase/migrations/20261231011000_w2_permission_matrix_caller_check.sql)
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

revoke all on function private.w2_can_read_permission_data(uuid) from public, anon, authenticated;
revoke all on function private.w2_can_read_tenant_permission_data() from public, anon, authenticated;
revoke all on function private.w2_user_tenant(uuid) from public, anon, authenticated;
revoke all on function private.w2_share_tenant(uuid, uuid) from public, anon, authenticated;
revoke all on function private.w2_service_identity() from public, anon, authenticated;
revoke all on function private.w2_role_row_writable(uuid, uuid) from public, anon;
grant execute on function private.w2_role_row_writable(uuid, uuid) to authenticated;
revoke all on function private.w2_is_admin_equivalent_role(uuid, uuid) from public, anon;
grant execute on function private.w2_is_admin_equivalent_role(uuid, uuid) to authenticated;
