-- 2026-12-04  one atomic path for saving per-user permission overrides
--
-- Before: the page upserted user_permission_overrides and then inserted an
-- activity_logs row from the browser, so a change could be saved with no log line
-- and a direct PostgREST call skipped the log entirely. This function does both in
-- one transaction, admin-only, tenant-scoped, and records the real before/after.
--
-- changes: {"invoices": {"view": true, "edit": false, "create": null, ...}, ...}
--   true = grant, false = explicit deny, null = back to the role.
-- Only the sections present in the payload are written.
--
-- Additive: new function only.

create or replace function public.save_user_permissions(_user_id uuid, _changes jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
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
