-- 20261229012000_migration_log_grants.sql
-- ============================================================================
-- سبب الملف: `migration_log` على المنشورة محمي بـ4 triggers (no_update،
-- no_delete، no_truncate، stamp)، و`service_role` معاه
-- `DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE`.
--
-- يعني الحماية على ساق واحدة: أي `disable trigger` لصيانة (أو نسيان يرجعها)
-- بينزّل الحماية كلها، والصلاحية لسه بتسمح بالتعديل والمسح على سجل ترحيل
-- المفروض إنه append-only. القرار اللي اتاخد في الريبو (`grant select, insert`)
-- لسه ما اتنفذش على القاعدة — الملف في الريبو بس.
--
-- الملف ده بيسحب الصلاحيات الزيادة وبس. التريجرات موجودة بالفعل ومش بتتلمس.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

-- revoke الأول: grant بيضيف مش بيسحب، والصلاحيات دي موجودة بالفعل.
revoke delete, truncate, update, trigger on public.migration_log from service_role;
grant select, insert on public.migration_log to service_role;

-- anon/authenticated: المنشورة مفيهاش أي صلاحية ليهم. السطرين بيثبتوا الحالة
-- لو الجدول اتعمل في بيئة تانية بصلاحيات افتراضية أوسع.
revoke all on public.migration_log from anon, authenticated;
