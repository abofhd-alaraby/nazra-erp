-- ============================================================================
-- -- H15 — تسجيل النسخة المعدّلة من ملف مسار العرض الواحد
--
-- السبب: الملف 20261228183000_h15_quote_single_path.sql كان فيه السطر
--     \set ON_ERROR_STOP on
-- وهو أمر كلاينت psql، مش SQL. psql -f بينفذ أوامر الـbackslash، فالملف كان
-- بينجح مع الرانر ويفشل مع supabase db reset:
--     ERROR: syntax error at or near "\" (SQLSTATE 42601)
-- فكان البناء من ميجريشنات الكوميت بيقف عنده، وكل اللي بعده ما بيتطبقش.
-- السطر اتشال. الرانر بيمرّر ON_ERROR_STOP=1 بنفسه، فالسطر كان مكررًا وضارًا.
---- الملف ما كانش فيه BEGIN;/COMMIT; من الأصل، وما اتضافش. نفس قاعدة ٥.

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
      ('20261228183000_h15_quote_single_path',
       '06e7981dced15fc925e3017c430cbe6a3f3a50a9028570843b3f9c08b59bade0',
       150,
       'published',
       now(),
       '{}',
       'same file, second version: removed the line \"\\set ON_ERROR_STOP on\" (a psql client command, not SQL) that made supabase db reset fail with SQLSTATE 42601. The file carried no transaction control before or after. Previous version in this log: row 53, sha256 7851f13ddf84d60f29811dad2556da41b96771e7b612bf5b3f163ec7cec1349a, 151 lines. This row records the new version; it does not replace the old one. psql -f executes backslash commands, so the file worked with the runner and failed with supabase db reset. Every execution we ran went through psql and the CLI never ran once, so the file passed on the only path we use and failed on the only path that builds from scratch. Rule 8 in self-check is the only check that sees the file before the CLI does.')
    on conflict (filename, file_sha256) do nothing;
  end if;
end $mig$;
