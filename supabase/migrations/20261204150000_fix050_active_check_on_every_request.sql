-- FIX-050 (3/3): a deactivated account dies on its next request, not in an hour.
--
-- Measured before this change: a deactivated user's open tab kept working. With the access
-- token it already held, reads on customers, invoices, payments and sales orders returned
-- 200 and an attachments insert returned 201. Only a page reload bounced to the login page.
-- The ban and the session revocation only affect new sign-ins, and nothing on the request
-- path looked at profiles.is_active, so every policy still passed.
--
-- Fix: the two helpers every policy already calls refuse to answer for an inactive profile.
-- get_current_tenant returns the caller's company and is used by the tenant predicates;
-- check_section_permission (through effective_section_permission) is used by the section
-- gates. Raising here fails the whole statement, so the next request dies within seconds
-- whatever token it carries. Anonymous callers are untouched: auth.uid() is null for them.

create or replace function public.is_active_member(_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  select coalesce((select p.is_active from public.profiles p where p.id = _user_id), false)
$function$;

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

create or replace function public.effective_section_permission(_user_id uuid, _section text, _action text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid;
  v_override boolean;
  v_role_id uuid;
  v_role_perm boolean;
begin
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
