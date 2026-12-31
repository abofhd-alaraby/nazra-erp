-- H08c — تعداد كتاب مجموع الإشعار الدائن وعضوية بنوده، وبيان الاكتمال.
--
-- **إزاي نعرف إن التعداد كامل:** بطريقتين مستقلتين على الكتالوج نفسه، مش على الذاكرة:
--   (أ) كل جسم دالة في pg_proc فيه INSERT/UPDATE/DELETE على الجدولين.
--   (ب) كل تريجر غير داخلي على الجدولين (pg_trigger) — لأن الكتابة على البنود
--       بتحصل من التطبيق مباشرة، فالتريجر هو اللي بيغطيها.
--
-- **حدود التعداد (مقولة صريحة، مش مسكوت عنها):**
--   ١. SQL الديناميكي: العمود "SQL ديناميكي" بيقول لو الدالة بتبني جملة بـEXECUTE.
--      لو ظهر true، الجسم مش مقروء بالعين ومايتحسبش مغطى. الحالي كله false.
--   ٢. الكتابة من التطبيق (INSERT/UPDATE مباشر على الجدولين من العميل) مش بتظهر
--      في pg_proc — وده بالظبط اللي بيغطيه التريجر، والتعداد بيورده في (ب).
--   ٣. الدوال في مخططات غير public مش مشمولة.

\pset border 2
\echo '— (أ) دوال بتكتب على الجدولين —'
WITH hit AS (
  SELECT p.proname, p.prosrc
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
)
SELECT proname,
       CASE WHEN (prosrc ~* 'insert[[:space:]]+into[[:space:]]+(public\.)?credit_notes'
                  OR prosrc ~* 'update[[:space:]]+(public\.)?credit_notes')
                 AND prosrc ~* 'set[[:space:]]+amount' THEN 'يكتب المجموع'
            WHEN (prosrc ~* 'insert[[:space:]]+into[[:space:]]+(public\.)?credit_note_items'
                  OR prosrc ~* 'update[[:space:]]+(public\.)?credit_note_items'
                  OR prosrc ~* 'delete[[:space:]]+from[[:space:]]+(public\.)?credit_note_items')
                 THEN 'يغيّر عضوية البنود'
            WHEN prosrc ~* 'insert[[:space:]]+into[[:space:]]+(public\.)?credit_notes'
                  OR prosrc ~* 'update[[:space:]]+(public\.)?credit_notes'
                 THEN 'يكتب credit_notes (بلا المجموع)'
       END AS "الأثر",
       (prosrc ~* 'execute[[:space:]]+(format[[:space:]]*\()?') AS "SQL ديناميكي"
FROM hit
WHERE prosrc ~* 'insert[[:space:]]+into[[:space:]]+(public\.)?credit_note(s|_items)'
   OR prosrc ~* 'update[[:space:]]+(public\.)?credit_note(s|_items)'
   OR prosrc ~* 'delete[[:space:]]+from[[:space:]]+(public\.)?credit_note(s|_items)'
ORDER BY 2, 1;

\echo ''
\echo '— (ب) تريجرات على الجدولين —'
SELECT c.relname AS "الجدول", t.tgname AS "التريجر", p.proname AS "الدالة",
       CASE WHEN t.tgtype & 1 = 1 THEN 'BEFORE' ELSE 'AFTER' END AS "التوقيت",
       CASE WHEN t.tgtype & 4 = 4 THEN 'INSERT'
            WHEN t.tgtype & 8 = 8 THEN 'DELETE'
            WHEN t.tgtype & 16 = 16 THEN 'UPDATE'
            ELSE '—' END AS "الحدث"
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc p ON p.oid = t.tgfoid
WHERE c.relname IN ('credit_notes','credit_note_items') AND NOT t.tgisinternal
ORDER BY 1, 2;
