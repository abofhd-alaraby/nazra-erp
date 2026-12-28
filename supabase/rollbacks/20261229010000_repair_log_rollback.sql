-- 20261229010000_repair_log_rollback.sql
-- ============================================================================
-- تراجع عن 20261229010000_repair_log.sql.
--
-- بيرجّع الحماية اللي الحزمة ضافتها وبس: التريجرات والدالة.
-- **الجدول وصفوفه مش بيتلمسوا.** على المنشورة، التطبيق مش بيعمل جدول أصلًا
-- (create table if not exists = no-op)، فتراجع بيدوّر على حاجة عمرها ما اتعملت
-- ويمسح ١٢٧ صف = الرجوع بقى أداة تدمير.
--
-- الصلاحيات مش بترجع: التراجع مش بيرجّع DELETE/UPDATE/TRUNCATE لـservice_role.
-- السبب: فتح الباب تاني أسوأ من سيبانه مقفول، والصفوف هي اللي بتتحمي.
-- لو محتاج الحالة القديمة بالحرف، ده قرار منفصل بيتكتب صريح.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop trigger if exists repair_log_no_update   on public.repair_log;
drop trigger if exists repair_log_no_delete   on public.repair_log;
drop trigger if exists repair_log_no_truncate on public.repair_log;

drop function if exists public.repair_log_append_only();

-- التعليقات اللي الحزمة كتبتها بتتشال، عشان ما تفضلش جملة بتوصّف حماية مش موجودة.
comment on table  public.repair_log is null;
comment on column public.repair_log.actor is null;
