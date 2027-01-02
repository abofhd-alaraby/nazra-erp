-- 20270102141000_repo_sync_restore_tenant_write_policies.sql
--
-- الفجوة: 20261230021000_h01a_provisioning_foundation.sql بيمسح كل سياسة كتابة
-- (INSERT/UPDATE/DELETE/ALL) على public.tenants وpublic.user_tenants في loop،
-- ومفيش أي ملف بعده في المستودع بيرجّعها. بناء من main @ 7ae8403 بينتهي بـ2 سياسة قراءة
-- بس على الجدولين.
--
-- على المنشورة: التراجع اتنفذ 2026-12-30 07:42:36Z باسم revert_h01a_tenant_policies.sql
-- (sha 83fc63458bad21501e2e923e75b767a8bd7a42188f9b3a18fac3ddce266b8220 · 53 سطر ·
-- touched: public.tenants, public.user_tenants)، والسبب المسجّل إن مسح الخمس سياسات
-- كسر خمس مسارات كتابة من العميل. الحالة المقيسة بعد التنفيذ: 7 سياسات على الجدولين
-- (5 كتابة + 2 قراءة)، مقروءة من pg_policies في 2027-01-02.
--
-- المصدر: pg_policies على المنشورة (qual/with_check بالنص)، مش مكتوب باليد.
--
-- سياسات الكتابة دي مستعملة فعلًا: ٤ مسارات من المتصفح بتكتب مباشرة على `tenants` و`user_tenants` (`platform/TenantsManagementPage:128` · `adminRepository:88` و`:94` · `TenantSettings:51`). الهدف إن الكتابة دي تتنقل لـRPC (`provision_tenant` / دوال منصة) وبعدها تتشال السياسات — بس الترتيب الصح إن النقل يحصل الأول، مش إن السياسات تتشال والبناء يبقى بلا مسار كتابة. الحزمة دي بتحافظ على السلوك الشغال لحد ما النقل يتم.
--
-- المصدر المقيس للمسارات الأربعة: `src/` في 8d6ca1e. `tenantContext.ts:175` و`:203` دوال
-- مساعدة بلا نداءات، مش مسارات شغالة.
--
-- مفيش كتابة على المنشورة.



drop policy if exists "Admins can create tenants" on public.tenants;
create policy "Admins can create tenants" on public.tenants for insert to authenticated with check has_role(auth.uid(), 'admin'::app_role);

drop policy if exists "Platform admins can insert tenants" on public.tenants;
create policy "Platform admins can insert tenants" on public.tenants for insert to authenticated with check is_platform_admin(auth.uid());

drop policy if exists "Platform admins can update tenants" on public.tenants;
create policy "Platform admins can update tenants" on public.tenants for update to authenticated using is_platform_admin(auth.uid()) with check is_platform_admin(auth.uid());

drop policy if exists "Tenant admins can update their tenant" on public.tenants;
create policy "Tenant admins can update their tenant" on public.tenants for update to authenticated using ((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));

drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;
create policy "Admins can manage tenant memberships" on public.user_tenants for all to authenticated using ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role));
