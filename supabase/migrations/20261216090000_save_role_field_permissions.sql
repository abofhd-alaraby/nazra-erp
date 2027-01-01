-- The permissions screen could switch a section on and off, but nothing could
-- write `role_field_permissions`, so the money rows could only be seeded by hand
-- (see 20261204170000_money_field_permission.sql). This adds the missing writer.
--
-- Guards are the ones save_role_section_permissions already uses: admin only, the
-- role must belong to the caller's company, the tenant is written explicitly, and
-- the write is an upsert so a row is never lost. Two things are stricter here:
--
--   1. A whitelist of (section, field) pairs. The money gate reads a fixed set of
--      fields; any other name would be a switch nobody reads, so it is refused
--      instead of stored.
--   2. Values must be real booleans. `null` is not "inherit" here — the gate treats
--      a missing row as visible, so absence is expressed by not sending the field.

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
  -- Exactly what the money gate reads. Adding a field here without a reader would
  -- hand the admin a switch that changes nothing.
  -- The four names the app reads (useMoneyVisibility). `invoices.money` and
  -- `customers.money` are the master switches for each screen; the two invoice
  -- columns are the ones the invoice screen reads field by field. Names that no
  -- reader asks for — `remaining`, or a customers column that no gate touches —
  -- are deliberately absent: a row nobody reads is a switch that changes nothing.
  c_allowed constant text[] := array[
    'invoices.money',
    'invoices.total_amount',
    'invoices.paid_amount',
    'customers.money'
  ];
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
      if not (v_key = any (c_allowed)) then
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
  'Writes the money field permissions a role may see. Admin only, same tenant, whitelisted fields.';
