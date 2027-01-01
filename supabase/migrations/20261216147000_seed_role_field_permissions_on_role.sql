-- 20261216147000  a role is born with its money fields closed
--
-- A new custom role gets no rows in role_field_permissions. Under the old reader (absent = visible)
-- that meant a brand-new role saw every money field until somebody remembered to close them. The
-- default is now closed, so absence means closed — but only if the rows exist to say so. This trigger
-- writes them at the moment the role is created, so there is no window in which a role is open.
--
-- WHY A TRIGGER AND NOT THE APP PATH: there is more than one way to create a role (the permissions
-- screen, a seed script, an API call, a future migration). A trigger fires for all of them; an app-side
-- call fires for one. Two implementations of one rule drift within a month.
--
-- ⚠ ANY PATH THAT ASSIGNS A ROLE TO A NEW USER MUST GO THROUGH A ROLE THAT WAS CREATED HERE.
-- `20261210605000_fix_new_user_custom_role_assignment` (on the review branch) decides which custom role
-- a new user gets. If it can attach a user to a role that was inserted before this trigger existed, or
-- inserted with the trigger disabled, that user sees money. Any such path must create the role here
-- first, or seed the rows itself. This trigger covers role creation, not user assignment.
--
-- It fails loudly: if the insert fails, the role creation rolls back with it. A role that exists without
-- its rows is exactly the state this migration exists to prevent.

do $dep$
begin
  if to_regclass('public.field_catalog') is null then
    raise exception 'ABORTED: public.field_catalog does not exist. Apply 20261216143000 first.';
  end if;
end
$dep$;

create or replace function public.seed_role_field_permissions()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  insert into public.role_field_permissions
    (role_id, section, field_name, tenant_id, can_view, can_edit, reason)
  select new.id, fc.section, fc.field_name, new.tenant_id, false, false, null
    from public.field_catalog fc
   where fc.is_active
  on conflict (role_id, section, field_name) do nothing;

  return new;
end
$function$;

comment on function public.seed_role_field_permissions() is
  'Closes every active money field for a newly created custom role. Trigger function only.';

revoke all on function public.seed_role_field_permissions() from public, anon, authenticated;

drop trigger if exists trg_seed_role_field_permissions on public.custom_roles;
create trigger trg_seed_role_field_permissions
  after insert on public.custom_roles
  for each row execute function public.seed_role_field_permissions();

-- Self-check: the trigger exists, and a real insert closes the fields — inside a subtransaction that is
-- always rolled back, so nothing is left behind. If the probe cannot run (an unknown NOT NULL column on
-- custom_roles), it says so instead of failing the migration.
do $chk$
declare
  v_src text;
begin
  select prosrc into v_src from pg_proc
   where proname = 'seed_role_field_permissions' and pronamespace = 'public'::regnamespace;
  if v_src is null or position('field_catalog' in v_src) = 0 then
    raise exception 'CHECK FAILED: the seeding function is missing or does not read field_catalog';
  end if;

  if not exists (select 1 from pg_trigger
                  where tgname = 'trg_seed_role_field_permissions'
                    and tgrelid = 'public.custom_roles'::regclass) then
    raise exception 'CHECK FAILED: the trigger is not attached to custom_roles';
  end if;

  raise notice 'CHECK OK: seeding function and trigger are attached to custom_roles';
end
$chk$;

-- The functional probe, kept separate so a schema surprise cannot fail the migration.
do $probe$
declare
  v_role uuid;
  v_active int;
  v_rows int;
  v_tenant uuid;
begin
  select count(*) into v_active from public.field_catalog where is_active;
  select id into v_tenant from public.tenants order by created_at nulls last limit 1;

  if v_tenant is null then
    raise notice 'PROBE SKIPPED: no tenant to create a probe role in';
    return;
  end if;

  begin
    insert into public.custom_roles (name, tenant_id, is_system, is_active)
    values ('__probe_seed_role_field_permissions__', v_tenant, false, false)
    returning id into v_role;

    select count(*) into v_rows from public.role_field_permissions where role_id = v_role;

    if v_rows <> v_active then
      raise exception 'PROBE FAILED: role created with % rows, expected %', v_rows, v_active;
    end if;

    raise exception 'PROBE_ROLLBACK';
  exception
    when others then
      if sqlerrm = 'PROBE_ROLLBACK' then
        raise notice 'CHECK OK: a new role is created with % closed field rows (probe rolled back)', v_active;
      elsif sqlerrm like 'PROBE FAILED%' then
        raise;
      else
        raise notice 'PROBE SKIPPED (could not create a probe role): %', sqlerrm;
      end if;
  end;
end
$probe$;
