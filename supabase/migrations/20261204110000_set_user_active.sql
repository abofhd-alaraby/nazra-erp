-- FIX-050 (2/3): deactivation must actually stop the person, not just paint a badge.
--
-- The app's client check was the only layer and it is a suggestion. The real switch
-- is the auth-level ban: GoTrue refuses a new sign-in for a banned user and refuses
-- to refresh an existing session, so a deactivated account loses its session within
-- one token lifetime instead of at the next page load.
--
-- One call does all of it, so the two states cannot disagree:
--   profiles.is_active   the app's own state (badges, lists, reports)
--   auth.users.banned_until  the real gate
--   auth.sessions / auth.refresh_tokens  killed immediately
--   audit_trail          who did it, to whom, before and after

create or replace function public.set_user_active(_user_id uuid, _active boolean)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
  v_tenant uuid;
  v_before boolean;
  v_was_banned timestamptz;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  if _user_id = auth.uid() then
    raise exception 'CANNOT_CHANGE_OWN_ACTIVATION';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  if not exists (
    select 1 from public.user_tenants ut
     where ut.user_id = _user_id and ut.tenant_id = v_tenant
  ) then
    raise exception 'TARGET_NOT_IN_TENANT';
  end if;

  select is_active into v_before from public.profiles where id = _user_id;
  if not found then
    raise exception 'PROFILE_NOT_FOUND';
  end if;

  select banned_until into v_was_banned from auth.users where id = _user_id;

  update public.profiles set is_active = _active where id = _user_id;

  update auth.users
     set banned_until = case when _active then null else now() + interval '100 years' end,
         updated_at = now()
   where id = _user_id;

  if not _active then
    -- end the live session now instead of waiting for the token to expire
    delete from auth.sessions where user_id::text = _user_id::text;
    delete from auth.refresh_tokens where user_id::text = _user_id::text;
  end if;

  insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
  values (
    v_tenant,
    auth.uid(),
    'profiles',
    _user_id,
    'UPDATE',
    jsonb_build_object('is_active', v_before, 'banned_until', v_was_banned),
    jsonb_build_object('is_active', _active, 'banned_until', case when _active then null else 'banned' end),
    array['is_active']
  );

  return jsonb_build_object('ok', true, 'user_id', _user_id, 'is_active', _active);
end;
$$;

revoke all on function public.set_user_active(uuid, boolean) from public, anon;
grant execute on function public.set_user_active(uuid, boolean) to authenticated;
