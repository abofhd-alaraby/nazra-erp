-- D-422: بوابة النسخة الاحتياطية — migration_log + عمر أقصى 24 ساعة. audit_trail مش داخلها.
-- سبب استبعاد audit_trail: تريجر النسخة بيسجل صف النسخة نفسه في audit_trail في نفس الثانية،
-- فالمقارنة كانت معناها «مفيش أي نشاط بعد النسخة» — تشديد بيقفل الشغل مش بيحميه.
--
-- بيرجع سطر واحد: OK|<وقت النسخة> أو BLOCK|<اسم الشرط>: <تفصيل>
\pset tuples_only on
\pset format unaligned
select (to_regclass('public.backup_runs') is not null) as has_bk \gset
\if :has_bk
with b as (
  select max(finished_at) as t from public.backup_runs where status = 'ok'
), m as (
  select max(applied_at) as t from public.migration_log
)
select case
  when (select t from b) is null then
    'BLOCK|شرط ١ (نسخة موجودة): مفيش نسخة احتياطية ناجحة مسجّلة'
  when (select t from b) < (select t from m) then
    'BLOCK|شرط ٢ (النسخة تغطي آخر تغيير سكيما): النسخة ' || (select t from b)::text
      || ' أقدم من آخر صف في migration_log ' || (select t from m)::text
  when (select t from b) < now() - interval '24 hours' then
    'BLOCK|شرط ٣ (عمر النسخة): النسخة ' || (select t from b)::text || ' أقدم من ٢٤ ساعة'
  else 'OK|' || (select t from b)::text
end;
\else
\echo 'BLOCK|شرط ١ (نسخة موجودة): جدول backup_runs مش موجود في القاعدة'
\endif
