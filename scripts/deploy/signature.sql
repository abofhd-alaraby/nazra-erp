-- signature.sql — بصمة الدوال اللي الرانر بيدّعي إنه قاسها بعد التنفيذ.
--
-- الملف ده كان ناقص من المستودع، وrun_package.sh بينادي عليه من غير ما يتأكد إنه
-- موجود: psql كان بيرجع «الملف مش موجود» على stderr، وgrep '^SIG_' كان بيرمي
-- الرسالة، فـSIG كانت بتطلع فاضية والرانر يطبع RESULT: OK ويكتب الصف
-- signature=[] — بوابة توقيع مش بوابة. القياس (2026-12-31): نفس السطر بـpsql
-- الحقيقي على ملف مش موجود بيرجع SIG=[] وكود خروج 0.
--
-- الرانر بيمرّر النمط في :pat (نص، بيتعمله اقتباس بـ:'pat') وبياخد سطور
-- SIG_<proname>=<md5(prosrc)>، سطر لكل دالة مطابقة. مفيش سطر = مفيش قياس.
\pset tuples_only on
\pset format unaligned
select 'SIG_' || p.proname || '=' || md5(p.prosrc)
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname ~ :'pat'
 order by 1;
