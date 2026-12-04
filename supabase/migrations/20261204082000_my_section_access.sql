-- 20261204082000_my_section_access.sql
-- Read-only helper for the app shell: the caller's effective permissions on every
-- section, resolved by check_section_permission (role grants + per-user overrides +
-- admin). Additive: one new function, no table or policy changes.
create or replace function public.my_section_access()
returns table (
  section text,
  can_view boolean,
  can_create boolean,
  can_edit boolean,
  can_delete boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with sections as (
    select distinct rsp.section from public.role_section_permissions rsp
  )
  select s.section,
         public.check_section_permission(auth.uid(), s.section, 'view'),
         public.check_section_permission(auth.uid(), s.section, 'create'),
         public.check_section_permission(auth.uid(), s.section, 'edit'),
         public.check_section_permission(auth.uid(), s.section, 'delete')
  from sections s
  order by s.section;
$$;

revoke all on function public.my_section_access() from public;
revoke all on function public.my_section_access() from anon;
grant execute on function public.my_section_access() to authenticated;
