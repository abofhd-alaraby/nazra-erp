-- 20261204093000_role_permissions_page_truth.sql
-- The permissions page read role_section_permissions through RLS, which filters on
-- tenant_id, while enforcement (check_section_permission -> effective_section_permission,
-- SECURITY DEFINER) reads the same table by role_id only. 60 of 108 rows carried a NULL
-- tenant_id, so the page showed "موظف مبيعات" with every toggle off while the checks let
-- that role create quotes, orders and invoices. Measured: 8 true rows for that role, 0
-- visible to the page.
--
-- 1) backfill the missing tenant from the role's own tenant (no permission changes)
-- 2) let a member read the permission rows of roles that belong to their company
-- 3) an atomic save RPC that never deletes, always writes tenant_id, verifies the role
--    belongs to the caller's company and logs before/after
begin;

update public.role_section_permissions rsp
   set tenant_id = cr.tenant_id
  from public.custom_roles cr
 where cr.id = rsp.role_id
   and rsp.tenant_id is null
   and cr.tenant_id is not null;

-- The policy was created by hand on the live database (supabase/repairs/policies_from_live.sql) and
-- no migration creates it, so a database built only from migrations does not have it yet.
do $$
begin
  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'role_section_permissions'
                and policyname = 'role_section_permissions_tenant_restrict_select') then
    alter policy role_section_permissions_tenant_restrict_select on public.role_section_permissions
      using (
        tenant_id = public.get_current_tenant()
        or role_id in (select cr.id from public.custom_roles cr where cr.tenant_id = public.get_current_tenant())
      );
  end if;
end $$;

commit;

create or replace function public.save_role_section_permissions(_role_id uuid, _changes jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tenant uuid;
  v_role_tenant uuid;
  v_section text;
  v_flags jsonb;
  v_before jsonb;
  v_after jsonb;
  v_changed int := 0;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  select tenant_id into v_role_tenant from public.custom_roles where id = _role_id;
  if v_role_tenant is null or v_role_tenant <> v_tenant then
    raise exception 'ROLE_NOT_IN_TENANT';
  end if;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_before
    from public.role_section_permissions
   where role_id = _role_id;

  for v_section, v_flags in select * from jsonb_each(_changes) loop
    insert into public.role_section_permissions
      (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
    values (
      _role_id, v_section, v_tenant,
      coalesce((v_flags->>'view')::boolean, false),
      coalesce((v_flags->>'create')::boolean, false),
      coalesce((v_flags->>'edit')::boolean, false),
      coalesce((v_flags->>'delete')::boolean, false))
    on conflict (role_id, section) do update set
      tenant_id  = v_tenant,
      can_view   = excluded.can_view,
      can_create = excluded.can_create,
      can_edit   = excluded.can_edit,
      can_delete = excluded.can_delete;

    v_changed := v_changed + 1;
  end loop;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_after
    from public.role_section_permissions
   where role_id = _role_id;

  insert into public.activity_logs (tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values)
  values (v_tenant, auth.uid(), 'role_permissions.update', 'custom_role', _role_id::text,
          (select name from public.custom_roles where id = _role_id), v_before, v_after);

  return jsonb_build_object('ok', true, 'changed', v_changed);
end;
$function$;

revoke all on function public.save_role_section_permissions(uuid, jsonb) from public;
revoke all on function public.save_role_section_permissions(uuid, jsonb) from anon;
grant execute on function public.save_role_section_permissions(uuid, jsonb) to authenticated;
