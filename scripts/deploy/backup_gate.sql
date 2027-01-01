-- D-422: بوابة النسخة الاحتياطية.
-- الحكم على صف النسخة: مش بس status='ok' — لازم الصف يشاور على ملف حقيقي وبوقت معقول.
--   القيد backup_runs_ok_shape بيمنع NULL؛ البوابة بتمنع صف بيقول «نجحت» ومشاور على لا شيء،
--   أو صف بتاريخ مستحيل (finished_at في المستقبل بيلغي الشرطين ٢ و٣ مع بعض).
--
-- البوابة دي بتمنع النسيان، مش التزوير:
--   بتمنع: مفيش نسخة · نسخة أقدم من آخر تغيير سكيما · نسخة أقدم من ٢٤ ساعة · صف بيشاور على لا شيء.
--   مش بتمنع: أي كود بمفتاح service_role يقدر يكتب صف ok بنفسه. البوابة بتثبت إن فيه سطر
--   بيقول إن نسخة نجحت، مش إن فيه نسخة.
--   اللي بيمنع التزوير مش هنا: كل حزمة بتتسجل في migration_log ببصمتها، والرانر بيرفض
--   أي حزمة مش متطابقة مع البصمة المتوقعة.
-- audit_trail مش داخلها: تريجر النسخة بيسجل صف النسخة نفسه في نفس الثانية.
--
-- المخرَج: OK|<finished_at>|<kind>|<size_bytes>|<cond2: applied|skipped>
--          BOOTSTRAP|<سبب>   ·   BLOCK|<اسم الشرط>: <تفصيل>
\pset tuples_only on
\pset format unaligned
select (to_regclass('public.backup_runs') is not null) as has_bk \gset
select (to_regclass('public.migration_log') is not null) as has_ml \gset
\if :has_bk
\if :has_ml
with good as (
  select r.*
    from public.backup_runs r
   where r.status = 'ok'
     and coalesce(r.size_bytes, 0) > 0
     and lower(r.sha256) ~ '^[0-9a-f]{64}$'
     and coalesce(btrim(r.location), '') <> ''
     and r.finished_at is not null
     and r.finished_at <= now()
),
   m as (select max(applied_at) as t from public.migration_log)
select case
  when (select max(finished_at) from good) is null then
    'BLOCK|شرط ١ (فيه صف نسخة يشاور على ملف): مفيش صف ok بحجم موجب وبصمة 64 hex ومسار ووقت ليس في المستقبل'
  when (select max(finished_at) from good) < (select t from m) then
    'BLOCK|شرط ٢ (النسخة تغطي آخر تغيير سكيما): النسخة ' || (select max(finished_at) from good)::text
      || ' أقدم من آخر صف في migration_log ' || (select max(applied_at) from public.migration_log)::text
  when (select max(finished_at) from good) < now() - interval '24 hours' then
    'BLOCK|شرط ٣ (عمر النسخة): النسخة ' || (select max(finished_at) from good)::text || ' أقدم من ٢٤ ساعة'
  else 'OK|' || (select max(finished_at) from good)::text
       || '|' || (select kind from good order by finished_at desc limit 1)
       || '|' || (select size_bytes from good order by finished_at desc limit 1)::text
       || '|cond2: ' || case when (select t from m) is null then 'skipped (migration_log فاضي)' else 'applied' end
end;
\else
with good as (
  select r.*
    from public.backup_runs r
   where r.status = 'ok'
     and coalesce(r.size_bytes, 0) > 0
     and lower(r.sha256) ~ '^[0-9a-f]{64}$'
     and coalesce(btrim(r.location), '') <> ''
     and r.finished_at is not null
     and r.finished_at <= now()
)
select case
  when (select max(finished_at) from good) is null then
    'BLOCK|شرط ١ (فيه صف نسخة يشاور على ملف): مفيش صف ok بحجم موجب وبصمة 64 hex ومسار ووقت ليس في المستقبل'
  when (select max(finished_at) from good) < now() - interval '24 hours' then
    'BLOCK|شرط ٣ (عمر النسخة): النسخة ' || (select max(finished_at) from good)::text || ' أقدم من ٢٤ ساعة'
  else 'OK|' || (select max(finished_at) from good)::text
       || '|' || (select kind from good order by finished_at desc limit 1)
       || '|' || (select size_bytes from good order by finished_at desc limit 1)::text
       || '|cond2: skipped (مفيش migration_log)'
end;
\endif
\else
\if :has_ml
select (exists(select 1 from public.migration_log)) as has_rows \gset
\if :has_rows
\echo 'BLOCK|شذوذ (الجدول ضاع): migration_log فيه صفوف وbackup_runs مش موجود — مش تأسيس، ده جدول ضاع'
\else
\echo 'BOOTSTRAP|تأسيس أول مرة: مفيش ميجريشنز ومفيش سجل نسخ — مفيش حاجة تتنسخ بعد'
\endif
\else
\echo 'BOOTSTRAP|تأسيس أول مرة: القاعدة فاضية — مفيش migration_log ولا backup_runs'
\endif
\endif
