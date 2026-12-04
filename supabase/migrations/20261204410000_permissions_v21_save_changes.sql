-- 2026-12-04  permissions screen v21: one atomic save RPC.
--
-- ADDITIVE ONLY: one new function. No table, column, policy, trigger or existing function is created,
-- changed or dropped. Rollback: supabase/rollbacks/20261204410000_permissions_v21_save_changes.rollback.sql
-- Objects it relies on already exist in the live database (see docs/permissions-v21-live-model.md).
--
-- Deployment note: create it as owner `postgres` from the SQL editor. The function is SECURITY DEFINER with
-- SET search_path = public, pg_temp, so the owner must be able to write user_permission_overrides,
-- user_permission_items, audit_trail and permission_matrix_cache.
--
-- Contract
--   save_user_permission_changes(_user_id uuid, _sections jsonb, _items jsonb) returns jsonb
--   _sections: {"invoices": {"view": true, "create": null, "edit": false, "delete": null}}
--              true/false = explicit override, null = clear the override (inherit; when all four are null the row is deleted, audited as DELETE). Absent flag = untouched.
--   _items:    {"invoices.print": true, "invoices.export": null}   key must exist in permission_catalog.
--              true/false = explicit allow/deny, null = remove the user row (inherit from the role).
--   Everything happens in one transaction: any exception rolls back every write.
--   Errors: 42501 PERMISSION_DENIED / NO_TENANT, P0002 USER_NOT_IN_TENANT, 22023 invalid input,
--           TARGET_IS_ADMIN (an admin is never blocked by overrides, so saving them would be misleading),
--           54000 TOO_MANY_CHANGES.
--   Audit: audit_trail, one row per changed row, same shape as track_changes: record_id = (to_jsonb(row)->>'id')::uuid,
--          before/after = to_jsonb(whole row), changed_fields = changed columns (never updated_at), '{}' for INSERT/DELETE.
--          No actual change = no row.
--   Cache: permission_matrix_cache rows of that user in that tenant are deleted in the same transaction.

create or replace function public.save_user_permission_changes(
  _user_id uuid,
  _sections jsonb default '{}'::jsonb,
  _items jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_actor    uuid := auth.uid();
  v_tenant   uuid;
  c_sections constant text[] := array['dashboard','customers','quotations','sales_orders','invoices',
                                      'products','inventory','purchase_orders','suppliers','payments',
                                      'accounting','expenses','treasury','employees','attendance',
                                      'tasks','reports','settings'];
  c_actions  constant text[] := array['view','create','edit','delete'];
  c_max      constant int := 200;
  v_sec      text;
  v_flags    jsonb;
  v_act      text;
  v_val      jsonb;
  v_key      text;
  v_total    int;
  v_done     int := 0;
  v_found    boolean;
  v_old      public.user_permission_overrides%rowtype;
  v_new      public.user_permission_overrides%rowtype;
  v_iold     public.user_permission_items%rowtype;
  v_inew     public.user_permission_items%rowtype;
  v_view     boolean;
  v_create   boolean;
  v_edit     boolean;
  v_delete   boolean;
  v_changed  text[];
begin
  if v_actor is null or not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;

  -- wrong-user guard: the target must belong to the caller's company
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if public.has_role(_user_id, 'admin'::public.app_role) then
    raise exception 'TARGET_IS_ADMIN' using errcode = '22023';
  end if;

  if _sections is null or jsonb_typeof(_sections) <> 'object'
     or _items is null or jsonb_typeof(_items) <> 'object' then
    raise exception 'invalid payload shape' using errcode = '22023';
  end if;

  -- bound the work of one call: sections count their flags, items count one each
  select coalesce(sum(case when jsonb_typeof(value) = 'object' then (select count(*) from jsonb_object_keys(value)) else 1 end), 0)
    into v_total from jsonb_each(_sections);
  v_total := v_total + (select count(*) from jsonb_object_keys(_items));
  if v_total > c_max then
    raise exception 'TOO_MANY_CHANGES' using errcode = '54000';
  end if;

  -- one writer at a time per (tenant, user)
  perform pg_advisory_xact_lock(hashtextextended(v_tenant::text || ':' || _user_id::text, 0));

  -- 1) section overrides
  for v_sec, v_flags in select key, value from jsonb_each(_sections) loop
    if not (v_sec = any (c_sections)) then
      raise exception 'unknown section %', v_sec using errcode = '22023';
    end if;
    if jsonb_typeof(v_flags) <> 'object' then
      raise exception 'invalid flags for %', v_sec using errcode = '22023';
    end if;
    for v_act, v_val in select key, value from jsonb_each(v_flags) loop
      if not (v_act = any (c_actions)) or jsonb_typeof(v_val) not in ('boolean', 'null') then
        raise exception 'invalid flag %.%', v_sec, v_act using errcode = '22023';
      end if;
    end loop;

    select * into v_old from public.user_permission_overrides
     where tenant_id = v_tenant and user_id = _user_id and section = v_sec for update;
    v_found := found;

    v_view   := case when v_flags ? 'view'   then (v_flags->>'view')::boolean   else v_old.can_view   end;
    v_create := case when v_flags ? 'create' then (v_flags->>'create')::boolean else v_old.can_create end;
    v_edit   := case when v_flags ? 'edit'   then (v_flags->>'edit')::boolean   else v_old.can_edit   end;
    v_delete := case when v_flags ? 'delete' then (v_flags->>'delete')::boolean else v_old.can_delete end;

    v_changed := array[]::text[];
    if v_view   is distinct from v_old.can_view   then v_changed := v_changed || 'can_view'::text;   end if;
    if v_create is distinct from v_old.can_create then v_changed := v_changed || 'can_create'::text; end if;
    if v_edit   is distinct from v_old.can_edit   then v_changed := v_changed || 'can_edit'::text;   end if;
    if v_delete is distinct from v_old.can_delete then v_changed := v_changed || 'can_delete'::text; end if;
    continue when cardinality(v_changed) = 0;

    -- all four flags cleared: remove the empty override row instead of keeping it
    if v_view is null and v_create is null and v_edit is null and v_delete is null then
      delete from public.user_permission_overrides where id = v_old.id;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_overrides', (to_jsonb(v_old)->>'id')::uuid,
              'DELETE', to_jsonb(v_old), null, '{}'::text[]);
      v_done := v_done + 1;
      continue;
    end if;

    insert into public.user_permission_overrides
      (tenant_id, user_id, section, can_view, can_create, can_edit, can_delete, created_by, updated_at)
    values (v_tenant, _user_id, v_sec, v_view, v_create, v_edit, v_delete, v_actor, now())
    on conflict (tenant_id, user_id, section) do update
      set can_view = excluded.can_view, can_create = excluded.can_create,
          can_edit = excluded.can_edit, can_delete = excluded.can_delete, updated_at = now()
    returning * into v_new;

    insert into public.audit_trail
      (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_permission_overrides', (to_jsonb(v_new)->>'id')::uuid,
            case when v_found then 'UPDATE' else 'INSERT' end,
            case when v_found then to_jsonb(v_old) end, to_jsonb(v_new),
            case when v_found then v_changed else '{}'::text[] end);
    v_done := v_done + 1;
  end loop;

  -- 2) catalog items (print, export, approve, sensitive ...)
  for v_key, v_val in select key, value from jsonb_each(_items) loop
    if jsonb_typeof(v_val) not in ('boolean', 'null')
       or not exists (select 1 from public.permission_catalog pc where pc.key = v_key) then
      raise exception 'invalid item %', v_key using errcode = '22023';
    end if;

    select * into v_iold from public.user_permission_items
     where tenant_id = v_tenant and user_id = _user_id and item_key = v_key for update;
    v_found := found;

    if jsonb_typeof(v_val) = 'null' then
      continue when not v_found;
      delete from public.user_permission_items where id = v_iold.id;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_items', (to_jsonb(v_iold)->>'id')::uuid, 'DELETE', to_jsonb(v_iold), null, '{}'::text[]);
      v_done := v_done + 1;
    else
      continue when v_found and v_iold.allowed = (v_val::text)::boolean;
      insert into public.user_permission_items (tenant_id, user_id, item_key, allowed, created_by, updated_at)
      values (v_tenant, _user_id, v_key, (v_val::text)::boolean, v_actor, now())
      on conflict (tenant_id, user_id, item_key) do update
        set allowed = excluded.allowed, created_by = v_actor, updated_at = now()
      returning * into v_inew;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_items', (to_jsonb(v_inew)->>'id')::uuid,
              case when v_found then 'UPDATE' else 'INSERT' end,
              case when v_found then to_jsonb(v_iold) end, to_jsonb(v_inew),
              case when not v_found then '{}'::text[]
                   when v_iold.created_by is distinct from v_inew.created_by then array['allowed','created_by']
                   else array['allowed'] end);
      v_done := v_done + 1;
    end if;
  end loop;

  if v_done > 0 then
    delete from public.permission_matrix_cache where user_id = _user_id and tenant_id = v_tenant;
  end if;

  return jsonb_build_object('ok', true, 'changed', v_done);
end
$function$;

revoke all on function public.save_user_permission_changes(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.save_user_permission_changes(uuid, jsonb, jsonb) to authenticated;
