-- 20261204084000_save_user_permissions_tenant_check.sql
-- save_user_permissions wrote the caller's tenant onto a row for a user who belongs to
-- another company: no cross-tenant write, but a wrong-user write. The target must now
-- be a member of the caller's tenant. Additive: CREATE OR REPLACE of the same signature.
CREATE OR REPLACE FUNCTION public.save_user_permissions(_user_id uuid, _changes jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_actor uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
  v_key text;
  v_flags jsonb;
begin
  if not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'غير مصرح: تعديل الصلاحيات لمدير النظام فقط';
  end if;

  v_tenant := public.get_current_tenant();

  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  -- wrong-user guard: the target must belong to the caller's company, otherwise the
  -- override lands on the caller's tenant for a user of another company.
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT';
  end if;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_before
    from public.user_permission_overrides
   where user_id = _user_id and tenant_id = v_tenant;

  for v_key, v_flags in select * from jsonb_each(_changes) loop
    insert into public.user_permission_overrides
      (tenant_id, user_id, section, can_view, can_create, can_edit, can_delete, created_by, updated_at)
    values (
      v_tenant, _user_id, v_key,
      (v_flags->>'view')::boolean, (v_flags->>'create')::boolean,
      (v_flags->>'edit')::boolean, (v_flags->>'delete')::boolean,
      v_actor, now())
    on conflict (tenant_id, user_id, section) do update set
      can_view   = excluded.can_view,
      can_create = excluded.can_create,
      can_edit   = excluded.can_edit,
      can_delete = excluded.can_delete,
      updated_at = now();
  end loop;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_after
    from public.user_permission_overrides
   where user_id = _user_id and tenant_id = v_tenant;

  insert into public.activity_logs
    (tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values)
  values (
    v_tenant, v_actor, 'permissions.update', 'user_permissions', _user_id::text,
    coalesce((select full_name from public.profiles where id = _user_id), _user_id::text),
    v_before, v_after);

  return jsonb_build_object('ok', true, 'before', v_before, 'after', v_after);
end
$function$;


revoke all on function public.save_user_permissions(uuid, jsonb) from public;
revoke all on function public.save_user_permissions(uuid, jsonb) from anon;
grant execute on function public.save_user_permissions(uuid, jsonb) to authenticated;
