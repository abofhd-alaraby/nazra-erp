-- 2026-12-04  make an explicit deny real on the policies that carry a role branch
--
-- 27 policy/action pairs on 15 tables are written as
--   tenant AND (has_role(admin) OR has_role(<role>) OR check_section_permission(section, action))
-- so a section deny can never remove access the role branch already grants: the
-- permissions screen would save a deny that does nothing.
--
-- Fix, additive and without touching the existing OR branches: for every such
-- policy add a RESTRICTIVE policy on the same table and command whose condition is
--   NOT explicit_section_deny(auth.uid(), section, action)
-- PERMISSIVE policies OR together and RESTRICTIVE policies AND on top, so the
-- result is exactly: (base OR role OR grant) AND NOT (explicit deny).
--
-- An explicit deny is a stored override row with that flag = false. There are no
-- such rows today, so nobody's access changes the moment this ships; it only makes
-- a deny effective from the moment an admin saves one.
--
-- The list is generated from pg_policies at migration time, never written by hand.

create or replace function public.explicit_section_deny(_user_id uuid, _section text, _action text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid;
  v_flag boolean;
begin
  -- the admin can never be denied anything, inside the tenant
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return false;
  end if;

  v_tenant := public.get_current_tenant();

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_flag
    from public.user_permission_overrides
   where user_id = _user_id
     and section = _section
     and tenant_id = v_tenant
   limit 1;

  -- false = explicit deny, true or null = no deny
  return coalesce(v_flag, false) = false and v_flag is not null;
end
$function$;

do $$
declare
  r record;
  pol text;
  act text;
begin
  for r in
    select tablename, cmd, section
    from (
      select tablename, cmd,
             (regexp_matches(coalesce(qual,'')||' '||coalesce(with_check,''),
                             '''([a-z_]+)''::text, ''(view|create|edit|delete)'''))[1] as section
      from pg_policies
      where schemaname='public'
        and permissive='PERMISSIVE'
        and (coalesce(qual,'')||coalesce(with_check,'')) like '%has_role%'
        and (coalesce(qual,'')||coalesce(with_check,'')) like '%check_section_permission%'
    ) s
    group by tablename, cmd, section
  loop
    act := case r.cmd when 'SELECT' then 'view' when 'INSERT' then 'create'
                      when 'UPDATE' then 'edit' else 'delete' end;
    pol := r.tablename || '_deny_' || lower(r.cmd) || '_' || r.section;

    if not exists (
      select 1 from pg_policies
      where schemaname='public' and tablename=r.tablename and policyname=pol
    ) then
      if r.cmd = 'INSERT' then
        execute format(
          'create policy %I on public.%I as restrictive for insert to authenticated with check (not public.explicit_section_deny(auth.uid(), %L, %L))',
          pol, r.tablename, r.section, act);
      else
        execute format(
          'create policy %I on public.%I as restrictive for %s to authenticated using (not public.explicit_section_deny(auth.uid(), %L, %L))',
          pol, r.tablename, lower(r.cmd), r.section, act);
      end if;
    end if;
  end loop;
end $$;
