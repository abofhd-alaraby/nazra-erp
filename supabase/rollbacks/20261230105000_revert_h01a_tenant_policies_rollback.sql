-- rollback: 20261230105000_revert_h01a_tenant_policies
drop policy if exists "Admins can create tenants" on public.tenants;
drop policy if exists "Platform admins can insert tenants" on public.tenants;
drop policy if exists "Platform admins can update tenants" on public.tenants;
drop policy if exists "Tenant admins can update their tenant" on public.tenants;
drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
