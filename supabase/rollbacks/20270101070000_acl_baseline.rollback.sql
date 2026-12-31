-- رجوع خط الأساس: يشيل الحارس واللقطة. **مابيلمسش منح أي دالة** — الترحيل
-- الأمامي نفسه مابيسحبش ومابيمنحش، فالرجوع مش بيعيد فتح صلاحيات.
begin;
drop function if exists public.nz_assert_function_acl();
drop function if exists public.nz_apply_acl_baseline();  -- من نسخة سابقة من الترحيل
drop table if exists public.nz_function_acl_allowlist;
drop table if exists public.nz_function_acl_baseline;   -- من نسخة سابقة
commit;
