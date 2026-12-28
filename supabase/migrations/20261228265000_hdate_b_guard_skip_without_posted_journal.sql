-- ============================================================================
-- H-DATE-B — النسخة المعدّلة والمرقّمة من جديد
--
-- أربع وقائع، كل واحدة بصمتها:
--   ١. اتنفذ على المنشورة باسم 20261228200000_hdate_b_fix_journal_dates
--      ببصمة 41f4a494… و89 سطر.
--   ٢. اتعاد ترقيمه لـ20261228205000 لأن 20261228200000 مكرر مع
--      h22_audit_retention_5y، والـCLI بيسجل النسخة مرة واحدة في
--      schema_migrations، فالتاني بيصطدم وبيوقف البناء.
--   ٣. المحتوى اتغيّر: التحكم في المعاملة اتشال (الرانر بيملكها)، واختبار
--      الحارس بيتخطى بـGUARD_SKIPPED لما مفيش قيد مرحّل بدل ما يرمي
--      GUARD_NOT_ENFORCING ويوقف بناء من الصفر.
--   ٤. البصمة الجديدة في الصف ده.
--
-- الصف القديم (الاسم القديم + البصمة القديمة) بيفضل زي ما هو: الملف اتنفذ
-- بالاسم ده فعلاً، وإعادة الترقيم بعده ما بتغيّرش ده.
-- ============================================================================

-- الجدول ده مش في الريبو: الرانر هو اللي بيدخل فيه (run_package.sh)، فقاعدة
-- مبنية من الصفر مفيهاش migration_log. الحزام: لو الجدول مش موجود، الصف
-- بيتخطى بصوت عالي بدل ما البناء يقع — والتخطي مش نجاح، فسببه مكتوب.
do $mig$
begin
  if to_regclass('public.migration_log') is null then
    raise notice 'MIGRATION_LOG_ABSENT: مفيش migration_log على القاعدة دي — الصف اتخطى';
  else
    insert into public.migration_log
      (filename, file_sha256, file_lines, environment, applied_at, touched_objects, note)
    values
      ('20261228205000_hdate_b_fix_journal_dates',
       'd34bacc38e063b3546e49c25e6ccb31a73d814d5de6ff79164e14ea8ca8eaf27',
       98,
       'published',
       now(),
       '{}',
       'same file, four facts, in order. (1) It ran on the published database as 20261228200000_hdate_b_fix_journal_dates with sha256 41f4a4947851f44df247229cf70595178c7c735de6d5e87624a68bcc0cfc1b48, 89 lines. (2) It was renumbered to 20261228205000 because 20261228200000 is also the version of h22_audit_retention_5y and the CLI records a version once in supabase_migrations.schema_migrations, so the second file failed with a duplicate key and the build stopped. (3) Its content changed: the transaction control was removed (the runner owns the transaction), and the guard that proves trg_prevent_posted_journal_mutation still blocks an edit now says GUARD_SKIPPED when the database has no posted journal to test with, instead of raising GUARD_NOT_ENFORCING and stopping a build from scratch - skipping is not a pass, and this note is where it is recorded. (4) This row carries the new hash and the name the file will run under. The row for the old name and the old hash stays as it is: the file did run under that name, and renaming it afterwards does not change that.')
    on conflict (filename, file_sha256) do nothing;
  end if;
end $mig$;
