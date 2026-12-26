-- 20261209193000_repo_sync_live_functions_six.sql - sha256(lines 2..N) = d5d900043547a485af80a1db506103856de2797a921d91e9382b50030351856f
--
-- Repo sync: six functions copied verbatim from the published database.
-- Not a rewrite. Each definition below is the output of pg_get_functiondef on the published
-- database, character for character, with the same signature, SECURITY DEFINER and search_path.
-- Verification: after applying this file to a reference copy that matches the published
-- fingerprints, md5(prosrc) for every function below is unchanged.
-- Not pushed to main, not merged.
--
-- function | md5(prosrc) before | md5(prosrc) after
-- effective_section_permission | b004aca9f5868340487ef2434bedf48a | b004aca9f5868340487ef2434bedf48a
-- get_current_tenant | 9da713bfdb199c50ced999412267a586 | 9da713bfdb199c50ced999412267a586
-- get_platform_role | 28a3c65993ffd18a29b995d901f12754 | 28a3c65993ffd18a29b995d901f12754
-- get_user_tenant_id | fedf9ec4eaade3f6407bdbe61ad93fc4 | fedf9ec4eaade3f6407bdbe61ad93fc4
-- get_user_tenants | da4bebf229d249c85c6856e42bd0b2e5 | da4bebf229d249c85c6856e42bd0b2e5
-- has_any_role | ac49362b4233e914c2adc423497421a5 | ac49362b4233e914c2adc423497421a5
--
BEGIN;

-- effective_section_permission - md5(prosrc) on the published database: b004aca9f5868340487ef2434bedf48a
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

-- get_current_tenant - md5(prosrc) on the published database: 9da713bfdb199c50ced999412267a586
CREATE OR REPLACE FUNCTION public.get_current_tenant()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- get_platform_role - md5(prosrc) on the published database: 28a3c65993ffd18a29b995d901f12754
CREATE OR REPLACE FUNCTION public.get_platform_role(_user_id uuid DEFAULT auth.uid())
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.platform_admins
  where user_id = _user_id and is_active = true and (auth.uid() is null or _user_id = auth.uid())
$function$;

-- get_user_tenant_id - md5(prosrc) on the published database: fedf9ec4eaade3f6407bdbe61ad93fc4
CREATE OR REPLACE FUNCTION public.get_user_tenant_id(_user_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select tenant_id from public.user_tenants
  where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid())
  order by is_default desc, joined_at asc limit 1
$function$;

-- get_user_tenants - md5(prosrc) on the published database: da4bebf229d249c85c6856e42bd0b2e5
CREATE OR REPLACE FUNCTION public.get_user_tenants(_user_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select tenant_id from public.user_tenants
  where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid())
$function$;

-- has_any_role - md5(prosrc) on the published database: ac49362b4233e914c2adc423497421a5
CREATE OR REPLACE FUNCTION public.has_any_role(_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (select 1 from public.user_roles where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid()))
$function$;

COMMIT;
