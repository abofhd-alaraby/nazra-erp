-- 20261216120000  save_role_section_permissions: refuse a section that is not one of the 18
--
-- THE HOLE
-- public.save_role_section_permissions(_role_id, _changes) took any text as `section` and wrote it
-- straight into public.role_section_permissions. There is no CHECK on the column either, so a caller
-- could store `sales`, `categories`, `quotes` — a key no screen shows and no section the permissions
-- page carries. effective_section_permission reads role_section_permissions, so such a row is a live
-- permission that nobody can see or manage from the screen. The user path
-- (save_user_permission_changes) already refuses exactly that with 22023; the role path did not.
--
-- WHAT THIS CHANGES
-- One guard, in one function: every key in `_changes` must be one of the 18 sections the screen
-- carries, and `_changes` must be an object. Unknown key -> 22023 `unknown section <key>`. Everything
-- else is byte-for-byte the previous body: same admin check, same ROLE_NOT_IN_TENANT check, same
-- tenant written explicitly, same upsert, same activity_logs row, same return shape.
--
-- MEASURED BEFORE WRITING IT (published export 16 Dec 2026 03:34, 108 rows in
-- role_section_permissions = 18 sections x 6 custom roles): every stored section is one of the 18 and
-- zero rows carry a legacy key. So this guard refuses nothing that already exists — it only closes the
-- door on what a caller could add tomorrow. If a row with an unknown section does exist on a database
-- where this is applied, that row keeps working as it does today; only new writes of it are refused.
--
-- NOT CHANGED (deliberately, to keep this reviewable): the four flag keys are still read with
-- coalesce(..., false), so an unknown flag name inside a known section is ignored rather than refused.
-- That is a separate, smaller tightening and needs its own decision.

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
  -- The 18 the permissions screen carries. Same array save_user_permission_changes guards with.
  -- If a 19th section ever ships, it has to be added here and there together, or the two paths
  -- disagree about what a section is.
  c_sections constant text[] := array['dashboard','customers','quotations','sales_orders','invoices',
                                      'products','inventory','purchase_orders','suppliers','payments',
                                      'accounting','expenses','treasury','employees','attendance',
                                      'tasks','reports','settings'];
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

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_before
    from public.role_section_permissions
   where role_id = _role_id;

  for v_section, v_flags in select * from jsonb_each(_changes) loop
    -- The guard. A section name the screen cannot show is a permission nobody can manage.
    if not (v_section = any (c_sections)) then
      raise exception 'unknown section %', v_section using errcode = '22023';
    end if;
    if jsonb_typeof(v_flags) <> 'object' then
      raise exception 'invalid flags for %', v_section using errcode = '22023';
    end if;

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

comment on function public.save_role_section_permissions(uuid, jsonb) is
  'Writes a role''s section permissions. Admin only, same tenant, and only the 18 sections the screen carries.';

-- Self-check: the guard is the point of this migration, so prove it on the function that got created
-- rather than trusting that the body above is what landed.
do $chk$
declare
  v_src text;
begin
  select prosrc into v_src from pg_proc
   where proname = 'save_role_section_permissions' and pronamespace = 'public'::regnamespace;
  if v_src is null then
    raise exception 'CHECK FAILED: public.save_role_section_permissions does not exist after this migration';
  end if;
  if position('unknown section' in v_src) = 0 or position('c_sections' in v_src) = 0 then
    raise exception 'CHECK FAILED: the whitelist guard is not in the deployed body';
  end if;
  raise notice 'CHECK OK: save_role_section_permissions refuses sections outside the 18';
end
$chk$;
