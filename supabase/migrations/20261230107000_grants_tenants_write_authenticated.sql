-- 20261230107000_grants_tenants_write_authenticated
-- الشغّالة عندها INSERT/UPDATE/DELETE على public.tenants وpublic.user_tenants
-- لدور authenticated، والبناء مكانش عنده (المنح ناقصة، مش الصلاحيات: سياسات RLS
-- موجودة في 20261230105000). منحة بلا سياسة = وصول بلا حد؛ هنا الاتنين موجودين.
--
-- الدليل من الكود (خمس مسارات كتابة من العميل بـauthenticated):
--   src/pages/platform/TenantsManagementPage.tsx:128   insert tenants
--   src/components/tenant/TenantSettings.tsx:51        update tenants
--   src/lib/repositories/adminRepository.ts:88         insert tenants
--   src/lib/repositories/adminRepository.ts:94         update tenants
--   src/lib/tenantContext.ts:203                       insert user_tenants
-- الحدود: RLS على الجدولين مفعّل، والسياسات الخمس (20261230105000) هي اللي
-- بتحدد أي صف يتكتب وأي دور يكتبه.

grant insert, update, delete on table public.tenants      to authenticated;
grant insert, update, delete on table public.user_tenants to authenticated;
