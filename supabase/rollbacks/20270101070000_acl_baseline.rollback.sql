-- رجوع خط أساس المنح: يشيل الحارس والجدول. مابيرجّعش أي منح — الترحيل ده
-- ماغيّرش منحًا أصلًا، عرّف أساسًا وحرس عليه.
begin;
drop function if exists public.nz_assert_function_acl();
drop table if exists public.nz_function_acl_baseline;
commit;
