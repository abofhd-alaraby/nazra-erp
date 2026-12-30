-- Per-user permission overrides + one place that resolves the effective permission.
-- Additive only: nothing is dropped, nothing is rewritten.
create table if not exists public.user_permission_overrides (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  user_id uuid not null,
  section text not null,
  can_view boolean,
  can_create boolean,
  can_edit boolean,
  can_delete boolean,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  unique (tenant_id, user_id, section)
);

alter table public.user_permission_overrides enable row level security;

drop policy if exists upo_select_self_or_admin on public.user_permission_overrides;
create policy upo_select_self_or_admin on public.user_permission_overrides
  for select to authenticated
  using (user_id = auth.uid() or public.has_role(auth.uid(), 'admin'::public.app_role));

drop policy if exists upo_write_admin on public.user_permission_overrides;
create policy upo_write_admin on public.user_permission_overrides
  for all to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

create index if not exists idx_upo_user on public.user_permission_overrides (user_id, tenant_id);

-- Effective permission: an explicit per-user override wins, otherwise the user's
-- custom role decides, and an admin always passes.
create or replace function public.effective_section_permission(_user_id uuid, _section text, _action text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_tenant uuid;
  v_override boolean;
  v_role_id uuid;
  v_role_perm boolean;
begin
  v_tenant := public.get_current_tenant();

  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_override
    from public.user_permission_overrides
   where user_id = _user_id
     and section = _section
     and tenant_id = v_tenant
   limit 1;

  if v_override is not null then
    return v_override;
  end if;

  select custom_role_id into v_role_id
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role_id is null then
    return false;
  end if;

  select case lower(_action)
           when 'view' then can_view
           when 'create' then can_create
           when 'edit' then can_edit
           when 'delete' then can_delete
         end
    into v_role_perm
    from public.role_section_permissions
   where role_id = v_role_id and section = _section
   limit 1;

  return coalesce(v_role_perm, false);
end
$function$;

grant execute on function public.effective_section_permission(uuid, text, text) to authenticated, service_role;
revoke execute on function public.effective_section_permission(uuid, text, text) from anon, public;
