-- catalog_signature.sql — البصمة اللي الرانر والاختبار الاتنين بيقيسوا بيها.
--
-- مصدر واحد: الرانر بيقراها قبل وبعد التنفيذ، واختبار القاعدة بيستخدمها لإثبات
-- «صفر أثر». قبل كده كان للاختبار بصمة تانية أضيق (أسماء علاقات وأعمدة بس)، فكان
-- ممكن تغيير بنية يعدي من غير ما الاختبار يشوفه — والبصمة الواسعة في الرانر لوحدها
-- مش دليل.
--
-- اللي مغطى: الدوال (توقيع الوسائط · security definer · proconfig · اللغة · المالك ·
-- ACL) · الجداول والأعمدة ومنحها وreloptions · الفهارس · تعريفات الـviews · الـrules ·
-- المشغلات (مع الدالة) · السياسات (مع الأدوار) · القيود · الأنواع والـenums · الامتدادات ·
-- الصلاحيات الافتراضية · معاملات التسلسلات · صلاحيات المخطط public.
-- اللي مش مغطى: صفوف البيانات · قيم التسلسلات الحالية · التعليقات · أدوار الكلستر.
-- مفيش \pset هنا بقصد: الرانر والاختبار بينادوا بـ-At. سطر \pset كان بيطبع
-- «Output format is unaligned.» كسطر أول، فالبصمة تطلع نص ثابت والاتنين يتساووا
-- دايمًا — مقارنة فاضية. الملف بيرجع سطر md5 واحد وبس.
select md5(string_agg(x, '|' order by x)) from (
  select 'F:'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||'):'||md5(p.prosrc)||':'||p.prosecdef::text||':'||coalesce(p.proconfig::text,'')||':'||coalesce(p.proacl::text,'')||':'||coalesce(l.lanname,'')||':'||coalesce(pg_get_userbyid(p.proowner),'') x
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace left join pg_language l on l.oid=p.prolang where n.nspname='public'
  union all
  select 'C:'||c.relname||':'||c.relkind::text||':'||c.relrowsecurity::text||':'||c.relforcerowsecurity::text||':'||coalesce(c.relacl::text,'')||':'||coalesce(c.reloptions::text,'')||':'||coalesce(pg_get_userbyid(c.relowner),'')
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relkind in ('r','v','m','p','f','S')
  union all
  select 'A:'||c.relname||'.'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull::text||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),'')||':'||coalesce(a.attacl::text,'')||':'||a.attidentity::text||':'||a.attgenerated::text
    from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace
    left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum
   where n.nspname='public' and a.attnum>0 and not a.attisdropped and c.relkind in ('r','v','m','p','f')
  union all
  select 'I:'||schemaname||'.'||indexname||':'||md5(indexdef) from pg_indexes where schemaname='public'
  union all
  select 'V:'||c.relname||':'||md5(pg_get_viewdef(c.oid))
    from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('v','m')
  union all
  select 'T:'||t.tgname||':'||t.tgrelid::regclass::text||':'||t.tgenabled::text||':'||t.tgfoid::regproc::text
    from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and not t.tgisinternal
  union all
  select 'P:'||pol.polname||':'||pol.polrelid::regclass::text||':'||pol.polcmd::text||':'||coalesce(pol.polroles::text,'')||':'||coalesce(pg_get_expr(pol.polqual,pol.polrelid),'')||':'||coalesce(pg_get_expr(pol.polwithcheck,pol.polrelid),'')
    from pg_policy pol join pg_class c on c.oid=pol.polrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public'
  union all
  select 'K:'||con.conname||':'||con.conrelid::regclass::text||':'||pg_get_constraintdef(con.oid)
    from pg_constraint con join pg_class c on c.oid=con.conrelid join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public'
  union all
  select 'Y:'||t.typname||':'||t.typtype::text||':'||coalesce(t.typrelid::text,'')||':'||coalesce(t.typacl::text,'')||':'||coalesce((select string_agg(e.enumlabel, ',' order by e.enumsortorder) from pg_enum e where e.enumtypid=t.oid),'')
    from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='public'
  union all
  select 'R:'||r.rulename||':'||c.relname||':'||md5(pg_get_ruledef(r.oid))
    from pg_rewrite r join pg_class c on c.oid=r.ev_class join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public'
  union all
  select 'X:'||e.extname||':'||e.extversion from pg_extension e
  union all
  select 'D:'||coalesce(pg_get_userbyid(d.defaclrole),'')||':'||coalesce(d.defaclnamespace::regnamespace::text,'')||':'||d.defaclobjtype::text||':'||d.defaclacl::text
    from pg_default_acl d
  union all
  select 'S:'||c.relname||':'||s.seqstart::text||':'||s.seqincrement::text||':'||s.seqmax::text||':'||s.seqmin::text||':'||s.seqcycle::text
    from pg_sequence s join pg_class c on c.oid=s.seqrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  union all
  select 'G:'||n.nspname||':'||coalesce(n.nspacl::text,'') from pg_namespace n where n.nspname='public'
) s;
