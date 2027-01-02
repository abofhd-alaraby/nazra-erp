-- 20270102141000_repo_sync_restore_tenant_write_policies.rollback.sql
-- تراجع: بيرجع حالة h01a (مفيش سياسات كتابة على الجدولين).

drop policy if exists "Admins can create tenants" on public.tenants;
drop policy if exists "Platform admins can insert tenants" on public.tenants;
drop policy if exists "Platform admins can update tenants" on public.tenants;
drop policy if exists "Tenant admins can update their tenant" on public.tenants;
drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
