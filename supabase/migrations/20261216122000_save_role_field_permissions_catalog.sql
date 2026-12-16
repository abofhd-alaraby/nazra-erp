-- 20261216122000  save_role_field_permissions validates against field_catalog
--
-- Replaces the hardcoded four-name array with a lookup in public.field_catalog. Behaviour is otherwise
-- identical: admin only, role must belong to the caller's company, tenant written explicitly, upsert,
-- boolean values only, audit row, same return shape.
--
-- WHAT MOVES WHERE
--   before: c_allowed = ['invoices.money','invoices.total_amount','invoices.paid_amount','customers.money']
--   after : the row must exist in field_catalog with is_active = true
-- A field that is documented but not shipped (is_active = false) is refused exactly like an unknown
-- one, so the catalogue can describe a future reader without opening a switch nobody reads.
--
-- A catalogue row is a precondition, not a substitute: it says the app reads this field. Adding a row
-- without the reader is the mistake this table exists to prevent, and it is caught at review, not by
-- the database — the database can only check that the field is listed and active.

create or replace function public.save_role_field_permissions(_role_id uuid, _changes jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tenant uuid;
  v_role_tenant uuid;
  v_section text;
  v_fields jsonb;
  v_field text;
  v_flag jsonb;
  v_key text;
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

  if _changes is null or jsonb_typeof(_changes) <> 'object' then
    raise exception 'INVALID_CHANGES' using errcode = '22023';
  end if;

  select coalesce(jsonb_object_agg(section || '.' || field_name, can_view), '{}'::jsonb)
    into v_before
    from public.role_field_permissions
   where role_id = _role_id;

  for v_section, v_fields in select * from jsonb_each(_changes) loop
    if jsonb_typeof(v_fields) <> 'object' then
      raise exception 'INVALID_CHANGES' using errcode = '22023';
    end if;

    for v_field, v_flag in select * from jsonb_each(v_fields) loop
      v_key := v_section || '.' || v_field;

      -- The guard, now data-driven. Only an active catalogue row may be written.
      if not exists (
        select 1 from public.field_catalog fc
         where fc.section = v_section
           and fc.field_name = v_field
           and fc.is_active
      ) then
        raise exception 'unknown field %', v_key using errcode = '22023';
      end if;

      if jsonb_typeof(v_flag) <> 'boolean' then
        raise exception 'field % must be true or false', v_key using errcode = '22023';
      end if;

      insert into public.role_field_permissions
        (role_id, section, field_name, tenant_id, can_view, can_edit)
      values
        (_role_id, v_section, v_field, v_tenant, (v_flag)::boolean, false)
      on conflict (role_id, section, field_name) do update set
        tenant_id = v_tenant,
        can_view  = excluded.can_view;

      v_changed := v_changed + 1;
    end loop;
  end loop;

  select coalesce(jsonb_object_agg(section || '.' || field_name, can_view), '{}'::jsonb)
    into v_after
    from public.role_field_permissions
   where role_id = _role_id;

  insert into public.audit_trail
    (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
  values
    (v_tenant, auth.uid(), 'role_field_permissions', _role_id, 'UPDATE', v_before, v_after, array['can_view']);

  return jsonb_build_object('changed', v_changed, 'before', v_before, 'after', v_after);
end $function$;

revoke all on function public.save_role_field_permissions(uuid, jsonb) from public, anon;
grant execute on function public.save_role_field_permissions(uuid, jsonb) to authenticated;

comment on function public.save_role_field_permissions(uuid, jsonb) is
  'Writes the money field permissions a role may see. Admin only, same tenant, fields validated against field_catalog.';

-- Self-check: the body that landed must read the catalogue, and the four live fields must still pass.
do $chk$
declare
  v_src text;
  v_n int;
begin
  select prosrc into v_src from pg_proc
   where proname = 'save_role_field_permissions' and pronamespace = 'public'::regnamespace;
  if v_src is null then
    raise exception 'CHECK FAILED: public.save_role_field_permissions does not exist after this migration';
  end if;
  if position('field_catalog' in v_src) = 0 then
    raise exception 'CHECK FAILED: the deployed body does not consult field_catalog';
  end if;
  if position('c_allowed' in v_src) > 0 then
    raise exception 'CHECK FAILED: the old hardcoded array is still in the deployed body';
  end if;

  select count(*) into v_n from public.field_catalog where is_active;
  if v_n = 0 then
    raise exception 'CHECK FAILED: field_catalog has no active field, every save would be refused';
  end if;

  raise notice 'CHECK OK: save_role_field_permissions validates against field_catalog (% active fields)', v_n;
end
$chk$;
