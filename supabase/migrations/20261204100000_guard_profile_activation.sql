-- FIX-050: a deactivated user could reactivate themselves.
-- "Users can update own profile" is a row policy with no column restriction, and
-- authenticated holds UPDATE on every column of public.profiles, is_active included.
-- So a suspended user could set is_active back to true.
--
-- Additive fix: a BEFORE UPDATE guard. Name/phone edits stay allowed for the owner;
-- changing is_active needs an admin of the same tenant. Service-role callers
-- (edge functions) have no auth.uid() and keep working.

create or replace function public.guard_profile_activation()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
  v_tenant uuid;
begin
  if new.is_active is not distinct from old.is_active then
    return new;
  end if;

  -- service role / migrations: no end user behind the statement
  if auth.uid() is null then
    return new;
  end if;

  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PROFILE_ACTIVATION_FORBIDDEN'
      using hint = 'حالة تفعيل الحساب تتغير من الإدارة فقط';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null or not exists (
    select 1 from public.user_tenants ut
     where ut.user_id = new.id and ut.tenant_id = v_tenant
  ) then
    raise exception 'TARGET_NOT_IN_TENANT';
  end if;

  return new;
end;
$$;

drop trigger if exists guard_profile_activation on public.profiles;
create trigger guard_profile_activation
  before update on public.profiles
  for each row execute function public.guard_profile_activation();
