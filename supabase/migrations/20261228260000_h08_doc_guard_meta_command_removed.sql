-- ============================================================================
-- -- H08 — تسجيل النسخة المعدّلة من ملف حراسة المستندات
--
-- السبب: الملف 20261228180000_h08_doc_guard.sql كان فيه السطر
--     \set ON_ERROR_STOP on
-- وهو أمر كلاينت psql، مش SQL. psql -f بينفذ أوامر الـbackslash، فالملف كان
-- بينجح مع الرانر ويفشل مع supabase db reset:
--     ERROR: syntax error at or near "\" (SQLSTATE 42601)
-- فكان البناء من ميجريشنات الكوميت بيقف عنده، وكل اللي بعده ما بيتطبقش.
-- السطر اتشال. الرانر بيمرّر ON_ERROR_STOP=1 بنفسه، فالسطر كان مكررًا وضارًا.
---- النسخة الأولى من الملف ده (على main) كانت بتفتح BEGIN; وتقفل COMMIT; — اتشالوا
-- لأن الرانر بيملك المعاملة (قاعدة ٥ بعد التعديل).

-- العيب عاش لأن كل تنفيذاتنا بتمر بـpsql، والـCLI ما اشتغلش ولا مرة: الملف كان
-- بينجح في المسار الوحيد اللي بنستخدمه، ويفشل في المسار الوحيد اللي بيبني من
-- الصفر. عشان كده قاعدة ٨ في self-check (ممنوع سطر يبدأ بـ\ في
-- supabase/migrations/) هي الفحص الوحيد اللي بيشوف الملف قبل ما الـCLI يشوفه.
--
-- السجل نفسه في القاعدة المنشورة، فالصف ده بيتكتب وقت تنفيذ الحزمة — مش من
-- الريبو. الحزمة مسجّلة هنا عشان تتنفذ مع أول حزمة بعد كده.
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
      ('20261228180000_h08_doc_guard',
       '4a6aa63c79f9c4dc57fcf9fc6f2de3a2ffe589a92926d8a2b2d36f80eda881ea',
       620,
       'published',
       now(),
       '{}',
       'same file, second version: removed the line \"\\set ON_ERROR_STOP on\" (a psql client command, not SQL). supabase db reset failed on it with SQLSTATE 42601, so a build from the repository stopped at this migration and applied nothing after it. The file carries no transaction control. Previous version in this log: sha256 fd71bf69ad754492b12debb228f9326e6ffa3a434b99726af96b296790e63cd2. This row records the new version; it does not replace the old one.')
    on conflict (filename, file_sha256) do nothing;
  end if;
end $mig$;
