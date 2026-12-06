-- Decisions ق-3 and ق-2 enforcement (approved 2026-12-06):
--   * a user_roles row must carry a custom role, except an admin row (tenant owners start as admin with none)
--   * when the custom role declares a base_role, the row's app_role must match it
-- Rollback: supabase/rollbacks/20261206103000_user_roles_custom_role_required.rollback.sql

create or replace function public.guard_user_roles_custom_role()
returns trigger
language plpgsql
set search_path to 'public'
as $f$
declare
  v_base public.app_role;
begin
  if new.custom_role_id is null then
    if new.role = 'admin'::public.app_role then
      return new;   -- tenant owner / admin without a custom role, as handle_new_user creates them
    end if;
    raise exception 'CUSTOM_ROLE_REQUIRED' using errcode = '23514';
  end if;

  select base_role into v_base from public.custom_roles where id = new.custom_role_id;
  if v_base is not null and v_base <> new.role then
    raise exception 'CUSTOM_ROLE_BASE_ROLE_MISMATCH (custom role base_role=%, row role=%)',
      v_base, new.role using errcode = '23514';
  end if;
  return new;
end;
$f$;

drop trigger if exists trg_guard_user_roles_custom_role on public.user_roles;
create trigger trg_guard_user_roles_custom_role
  before insert or update on public.user_roles
  for each row execute function public.guard_user_roles_custom_role();
