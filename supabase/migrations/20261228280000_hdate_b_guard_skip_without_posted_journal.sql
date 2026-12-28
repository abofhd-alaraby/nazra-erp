-- ============================================================================
-- H-DATE-B — تسجيل النسخة المعدّلة من ملف تصحيح تواريخ القيود
--
-- السبب: الملف 20261228200000_hdate_b_fix_journal_dates.sql بيعمل اختبار لنفسه:
-- بيدوّر على قيد مرحّل ويحاول يعدّل تاريخه، ولو التريجر منعه يبقى شغال.
-- على قاعدة مبنية من الصفر مفيش ولا قيد مرحّل، فـ_jid بيفضل null، فالـupdate
-- بيلمس صفر صفوف، فمفيش استثناء، فالفحص بيقرا ده «التريجر مش شغال» ويوقف
-- البناء كله عند الملف ده (306 من 315 كانوا اتطبقوا).
--
-- الإصلاح: لو مفيش قيد مرحّل، الفحص يتخطى ويقول GUARD_SKIPPED بصوت عالي —
-- التخطي مش نجاح، وهو مسجل هنا في الـnote زي cond2: skipped في البوابة.
-- واتشال كمان begin;/commit; لأن الرانر بيملك المعاملة.
--
-- السجل نفسه في القاعدة المنشورة، فالصف ده بيتكتب وقت تنفيذ الحزمة — مش من
-- الريبو.
-- ============================================================================

insert into public.migration_log
  (filename, file_sha256, file_lines, environment, applied_at, touched_objects, note)
values
  ('20261228200000_hdate_b_fix_journal_dates',
   'd34bacc38e063b3546e49c25e6ccb31a73d814d5de6ff79164e14ea8ca8eaf27',
   98,
   'published',
   now(),
   '{}',
   'same file, second version. Two changes. (1) The guard that proves trg_prevent_posted_journal_mutation still blocks an edit looked for a posted journal (select id into _jid from public.journals where is_posted = true limit 1) and, on a database built from scratch, found none: _jid stayed null, the update matched zero rows, no exception was raised, and the guard reported GUARD_NOT_ENFORCING and stopped the build. It now says GUARD_SKIPPED out loud and moves on - skipping is not a pass, and this note is where it is recorded, the same way the gate reports cond2: skipped. (2) Removed begin; / commit; - the runner owns the transaction, and a migration that commits it early is what the runner was written to prevent. Previous version in this log: sha256 41f4a4947851f44df247229cf70595178c7c735de6d5e87624a68bcc0cfc1b48, 89 lines. This row records the new version; it does not replace the old one.')
on conflict (filename, file_sha256) do nothing;
