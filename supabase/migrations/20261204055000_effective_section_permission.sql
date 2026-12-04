-- 2026-12-04  effective_section_permission in a real migration
--
-- The function existed only in supabase/repairs/user_permission_overrides.sql, so a
-- database built from migrations alone did not have it, and the RLS check below
-- (20261204060000) would have failed there. This migration creates it explicitly,
-- with the same body as the live database plus a hardened search_path.
--
-- Order of evaluation (the contract the Users & Permissions screen relies on):
--   1. admin role                          -> allow
--   2. user_permission_overrides row       -> that value (true or false)
--   3. role_section_permissions of the role-> that value
--   4. anything else                       -> deny
--
-- Additive: CREATE OR REPLACE only, no table/policy/data touched.

CREATE OR REPLACE FUNCTION public.effective_section_permission(
  _user_id uuid,
  _section text,
  _action text
)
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
   where user_id = _user_id
     and section = _section
     and tenant_id = v_tenant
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
