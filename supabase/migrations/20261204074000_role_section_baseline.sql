-- 2026-12-04  role baseline derived from the live policies
--
-- The permissions screen showed role_section_permissions, which is all-false for
-- every custom role, so a sales user looked like he could do nothing while the RLS
-- policies grant him invoices through has_role(). This table records what each
-- legacy role actually grants, derived from the policies themselves, so the screen
-- can show the real effective value.
--
-- effective = admin
--          OR ( baseline(role) OR section_permission(custom role) OR grant override )
--             AND NOT deny override
--
-- Additive: new table, new functions, no policy touched.

create table if not exists public.role_section_baseline (
  role    public.app_role not null,
  section text not null,
  action  text not null check (action in ('view','create','edit','delete')),
  source  text not null default 'policy',
  created_at timestamptz not null default now(),
  primary key (role, section, action)
);

alter table public.role_section_baseline enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='role_section_baseline' and policyname='rsb_read') then
    create policy rsb_read on public.role_section_baseline for select to authenticated using (true);
  end if;
end $$;

insert into public.role_section_baseline (role, section, action, source)
select distinct r.role::public.app_role, p.section,
       case p.cmd when 'SELECT' then 'view' when 'INSERT' then 'create'
                  when 'UPDATE' then 'edit' else 'delete' end,
       'policy'
from (
  select cmd,
         (regexp_matches(coalesce(qual,'')||' '||coalesce(with_check,''),
                         '''([a-z_]+)''::text, ''(view|create|edit|delete)'''))[1] as section,
         coalesce(qual,'')||' '||coalesce(with_check,'') as expr
  from pg_policies
  where schemaname='public'
    and (coalesce(qual,'')||coalesce(with_check,'')) like '%check_section_permission%'
    and (coalesce(qual,'')||coalesce(with_check,'')) like '%has_role%'
) p
cross join lateral (
  select (regexp_matches(p.expr, 'has_role\(auth\.uid\(\), ''([a-z_]+)''', 'g'))[1] as role
) r
where p.section is not null and r.role is not null
on conflict do nothing;

create or replace function public.effective_section_permission_full(_user_id uuid, _section text, _action text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid;
  v_role public.app_role;
  v_custom uuid;
  v_base boolean := false;
  v_section_perm boolean := false;
  v_override boolean;
begin
  -- the admin can never be denied anything inside the tenant
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select role, custom_role_id into v_role, v_custom
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  select exists (
    select 1 from public.role_section_baseline b
     where b.role = v_role and b.section = _section and b.action = lower(_action)
  ) into v_base;

  if v_custom is not null then
    select case lower(_action)
             when 'view' then can_view when 'create' then can_create
             when 'edit' then can_edit else can_delete end
      into v_section_perm
      from public.role_section_permissions
     where role_id = v_custom and section = _section
     limit 1;
  end if;

  select case lower(_action)
           when 'view' then can_view when 'create' then can_create
           when 'edit' then can_edit else can_delete end
    into v_override
    from public.user_permission_overrides
   where user_id = _user_id and section = _section and tenant_id = v_tenant
   limit 1;

  -- an explicit deny wins over everything except the admin
  if v_override is not null and v_override = false then
    return false;
  end if;

  if v_override is true then
    return true;
  end if;

  return coalesce(v_base, false) or coalesce(v_section_perm, false);
end
$function$;

create or replace function public.user_permission_matrix(_user_id uuid)
returns table (
  section text,
  action text,
  role_baseline boolean,
  section_permission boolean,
  override_value boolean,
  effective boolean
)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  return query
  select s.section, a.action,
         exists (select 1 from public.role_section_baseline b
                  where b.role = ur.role and b.section = s.section and b.action = a.action) as role_baseline,
         coalesce((select case a.action
                            when 'view' then rsp.can_view when 'create' then rsp.can_create
                            when 'edit' then rsp.can_edit else rsp.can_delete end
                     from public.role_section_permissions rsp
                    where rsp.role_id = ur.custom_role_id and rsp.section = s.section
                    limit 1), false) as section_permission,
         (select case a.action
                   when 'view' then upo.can_view when 'create' then upo.can_create
                   when 'edit' then upo.can_edit else upo.can_delete end
            from public.user_permission_overrides upo
           where upo.user_id = _user_id and upo.section = s.section
             and upo.tenant_id = public.get_current_tenant()
           limit 1) as override_value,
         public.effective_section_permission_full(_user_id, s.section, a.action) as effective
  from public.user_roles ur
  cross join (values
    ('dashboard'),('customers'),('quotations'),('sales_orders'),('invoices'),
    ('products'),('inventory'),('purchase_orders'),('suppliers'),('payments'),
    ('accounting'),('expenses'),('treasury'),('employees'),('attendance'),
    ('tasks'),('reports'),('settings')
  ) as s(section)
  cross join (values ('view'),('create'),('edit'),('delete')) as a(action)
  where ur.user_id = _user_id
    and ur.tenant_id = public.get_current_tenant();
end
$function$;
