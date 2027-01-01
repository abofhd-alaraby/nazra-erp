-- 20261229011000_repair_metrics_snapshot_rollback.sql
-- ============================================================================
-- تراجع عن 20261229011000_repair_metrics_snapshot.sql.
--
-- بيرجّع الحماية اللي الحزمة ضافتها وبس: التريجرات والدالة والتعليق.
-- **الجدول وصفوفه مش بيتلمسوا.** على المنشورة التطبيق مش بيعمل جدول أصلًا
-- (create table if not exists = no-op)، فتراجع بيدوّر على حاجة عمرها ما اتعملت
-- ويمسح 36 صف قياس = الرجوع بقى أداة تدمير.
--
-- الصلاحيات مش بترجع: التراجع مش بيرجّع DELETE/UPDATE/TRUNCATE/TRIGGER
-- لـservice_role. فتح الباب تاني أسوأ من سيبانه مقفول.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop trigger if exists repair_metrics_snapshot_no_update   on public.repair_metrics_snapshot;
drop trigger if exists repair_metrics_snapshot_no_delete   on public.repair_metrics_snapshot;
drop trigger if exists repair_metrics_snapshot_no_truncate on public.repair_metrics_snapshot;

drop function if exists public.repair_metrics_snapshot_append_only();

-- رجوع بيشيل الحماية ويسيب تعليق بيقول «محمي» أسوأ من مفيش تعليق.
comment on table public.repair_metrics_snapshot is null;
