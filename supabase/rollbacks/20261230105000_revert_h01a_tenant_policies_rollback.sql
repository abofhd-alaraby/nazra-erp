-- rollback: 20261230105000_revert_h01a_tenant_policies

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230105000_revert_h01a_tenant_policies%'
  ) then
    raise exception 'rollback 20261230105000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;
drop policy if exists "Admins can create tenants" on public.tenants;
drop policy if exists "Platform admins can insert tenants" on public.tenants;
drop policy if exists "Platform admins can update tenants" on public.tenants;
drop policy if exists "Tenant admins can update their tenant" on public.tenants;
drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
