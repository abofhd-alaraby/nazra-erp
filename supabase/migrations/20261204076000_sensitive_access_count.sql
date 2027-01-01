-- 2026-12-04  real count for the security banner
--
-- The banner showed the number of users in the tenant, which says nothing about
-- who can reach financial data. This counts the users whose effective permission
-- includes view on any sensitive section, using the same resolution as the page.

create or replace function public.count_users_with_sensitive_access()
returns integer
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
  with sensitive(section) as (
    values ('payments'), ('accounting'), ('expenses'), ('treasury')
  ),
  users_in_tenant as (
    select distinct ur.user_id
      from public.user_roles ur
     where ur.tenant_id = public.get_current_tenant()
  )
  select count(*)::int
    from users_in_tenant u
   where exists (
     select 1 from sensitive s
      where public.effective_section_permission_full(u.user_id, s.section, 'view')
   );
$function$;

revoke all on function public.count_users_with_sensitive_access() from public;
revoke all on function public.count_users_with_sensitive_access() from anon;
grant execute on function public.count_users_with_sensitive_access() to authenticated;
