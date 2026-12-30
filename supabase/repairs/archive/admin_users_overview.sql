-- Admin-only directory: users of the current tenant with their email, role and last sign-in.
-- Email lives in auth.users, which the client cannot read directly; this function exposes it
-- to tenant admins only. Never returns password hashes or any secret.
create or replace function public.admin_users_overview()
returns table (
  user_id uuid,
  email text,
  full_name text,
  role text,
  custom_role text,
  last_sign_in_at timestamptz,
  created_at timestamptz,
  is_active boolean,
  phone text
)
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_tenant uuid;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'not authorized';
  end if;

  v_tenant := public.get_current_tenant();

  return query
    select u.id,
           u.email::text,
           coalesce(p.full_name, u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1))::text,
           ur.role::text,
           cr.name,
           u.last_sign_in_at,
           u.created_at,
           coalesce(p.is_active, true),
           p.phone
      from auth.users u
      left join public.profiles p on p.id = u.id
      left join public.user_roles ur on ur.user_id = u.id and ur.tenant_id = v_tenant
      left join public.custom_roles cr on cr.id = ur.custom_role_id
     where exists (select 1 from public.user_tenants ut where ut.user_id = u.id and ut.tenant_id = v_tenant)
        or ur.user_id is not null
     order by u.created_at desc;
end
$function$;

grant execute on function public.admin_users_overview() to authenticated, service_role;
revoke execute on function public.admin_users_overview() from anon, public;
