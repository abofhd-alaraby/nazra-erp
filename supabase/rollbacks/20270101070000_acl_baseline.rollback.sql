-- رجوع خط أساس المنح: يشيل القايمة البيضا والحارس. **مابيرجّعش** منح PUBLIC
-- لأي دالة — الرجوع مش بيعيد فتح صلاحيات اتقفلت.
begin;
drop function if exists public.nz_assert_function_acl();
drop function if exists public.nz_apply_acl_baseline();
drop table if exists public.nz_function_acl_allowlist;
commit;
