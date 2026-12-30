-- 20261230105000_revert_h01a_tenant_policies
-- 20261230021000_h01a_provisioning_foundation.sql بيمسح كل سياسة INSERT/UPDATE/DELETE/ALL
-- على public.tenants وpublic.user_tenants. الميجريشن دي بترجّع الخمس سياسات بنصهم
-- الحرفي — نفس النص اللي اتنفذ على الشغالة ٣٠ ديسمبر ٠٧:٤٢Z
-- (revert_h01a_tenant_policies.sql · migration_log صف ٥٩).
--
-- المصدر: 20261229184500_policies_from_live.sql، ومطابق لكتالوج الشغّالة قبل المسح.
-- السبب: التطبيق لسه بيكتب على الجدولين من العميل في خمس مسارات
-- (TenantsManagementPage.tsx:128 · TenantSettings.tsx:51 · adminRepository.ts:88,94 ·
--  tenantContext.ts:203)، فمسح السياسات بيكسرهم.

-- 1) tenants · INSERT
drop policy if exists "Admins can create tenants" on public.tenants;
create policy "Admins can create tenants" on public.tenants
  for insert to authenticated with check (has_role(auth.uid(), 'admin'::app_role));

-- 2) tenants · INSERT
drop policy if exists "Platform admins can insert tenants" on public.tenants;
create policy "Platform admins can insert tenants" on public.tenants
  for insert to authenticated with check (is_platform_admin(auth.uid()));

-- 3) tenants · UPDATE
drop policy if exists "Platform admins can update tenants" on public.tenants;
create policy "Platform admins can update tenants" on public.tenants
  for update to authenticated
  using (is_platform_admin(auth.uid())) with check (is_platform_admin(auth.uid()));

-- 4) tenants · UPDATE
drop policy if exists "Tenant admins can update their tenant" on public.tenants;
create policy "Tenant admins can update their tenant" on public.tenants
  for update to authenticated
  using ((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));

-- 5) user_tenants · ALL
drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
create policy "Admins can manage tenant memberships" on public.user_tenants
  for all to authenticated
  using ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));
