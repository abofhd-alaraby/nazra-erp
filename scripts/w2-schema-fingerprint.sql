-- ============================================================================
-- W2 · بصمة مخطط (public + private) — أساس محفوظ ومقارنة تفشل تلقائيًا
-- الاستخدام: psql "$DB" -X -At -f scripts/w2-schema-fingerprint.sql | sort
-- كل سطر: نوع|مفتاح|قيمة. التغطية:
--   fn    الدوال: توقيع + md5(الجسم) + prosecdef + proconfig + القيم الافتراضية للوسائط + المالك
--   acl   منح الدوال بالتوقيع الكامل (grantee + privilege)
--   pol   السياسات: cmd/qual/with_check/roles
--   rel   الجداول والتسلسلات: علَم RLS + المالك + نوع الكائن
--   trg   المشغّلات: الحالة
--   tab   منح الجداول لكل دور عميل (anon/authenticated/service_role)
--   col   منح الأعمدة لكل دور عميل
--   sch   منح المخططات لكل دور عميل
--   dacl  المنح الافتراضية (pg_default_acl)
--   seq   التسلسلات: المالك + علَم المنح
--   idx   الفهارس: الاسم + التعريف
--   con   القيود: الاسم + النوع + التعريف
--   coldef الأعمدة: الترتيب + النوع + إلزامية القيمة + الهوية + التوليد + الافتراضي + تعليق العمود
--   cmt    التعليقات: الجداول والعروض والتسلسلات والدوال
--   view  العروض: الاسم + التعريف
-- مش مغطّى (مقصود، وبيتقال في التقرير): محتوى الجداول · الإحصاءات · الأدوار نفسها ·
--   سياسات RLS على مستوى الأعمدة (مفيش في القاعدة) · إعدادات الخادم · الكائنات برّه
--   النطاقين (public/private) ما عدا منح المخططات.
-- ============================================================================
-- (مراجعة ١٠١، البند ١) **مالك الدالة** بقى في السطر: كان غايب، فدالة ممكن ترجع
-- لمالك مختلف (وبالتالي تتغلّب على RLS أو تشتغل بصلاحيات تانية) والبصمة ما تلاحظش.
-- الترتيب: نوع|توقيع|md5(الجسم)|prosecdef|proconfig|md5(الوسائط)|المالك
select 'fn|'||p.oid::regprocedure::text||'|'||md5(coalesce(p.prosrc,''))||'|'||p.prosecdef||'|'||coalesce(array_to_string(p.proconfig,','),'')||'|'||md5(coalesce(pg_get_function_arguments(p.oid),''))||'|'||pg_get_userbyid(p.proowner)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')
union all
select 'acl|'||p.oid::regprocedure::text||'|'||case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end||'|'||a.privilege_type
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f',p.proowner))) a on true
where n.nspname in ('public','private')
union all
select 'pol|'||schemaname||'.'||tablename||'.'||policyname||'|'||cmd||'|'||md5(coalesce(qual,''))||'|'||md5(coalesce(with_check,''))||'|'||array_to_string(roles,',')
from pg_policies where schemaname in ('public','private')
union all
select 'rel|'||n.nspname||'.'||c.relname||'|'||c.relrowsecurity||'|'||c.relforcerowsecurity||'|'||pg_get_userbyid(c.relowner)||'|'||c.relkind::text
from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private') and c.relkind in ('r','p','S','v','m')
union all
select 'trg|'||n.nspname||'.'||c.relname||'|'||t.tgname||'|'||t.tgenabled::text
from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
where not t.tgisinternal and n.nspname in ('public','private')
union all
select 'tab|'||n.nspname||'.'||c.relname||'|'||r.role||'|'||priv
from pg_class c join pg_namespace n on n.oid=c.relnamespace
cross join unnest(array['anon','authenticated','service_role']) r(role)
cross join unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) priv
where n.nspname in ('public','private') and c.relkind in ('r','p')
  and has_table_privilege(r.role, c.oid, priv)
union all
select 'col|'||table_schema||'.'||table_name||'.'||column_name||'|'||grantee||'|'||privilege_type
from information_schema.column_privileges
where table_schema in ('public','private') and grantee in ('anon','authenticated','service_role')
union all
select 'sch|'||n.nspname||'|'||r.role||'|'||priv
from pg_namespace n cross join unnest(array['anon','authenticated','service_role']) r(role)
cross join unnest(array['USAGE','CREATE']) priv
where n.nspname in ('public','private','auth','storage') and has_schema_privilege(r.role, n.oid, priv)
union all
select 'dacl|'||coalesce(pg_get_userbyid(d.defaclrole),'?')||'|'||d.defaclobjtype::text||'|'||
       coalesce((select string_agg(case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end||':'||a.privilege_type, ',' order by 1)
                 from aclexplode(d.defaclacl) a),'')
from pg_default_acl d
union all
select 'seq|'||n.nspname||'.'||c.relname||'|'||pg_get_userbyid(c.relowner)
from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private') and c.relkind='S'
union all
select 'idx|'||schemaname||'.'||indexname||'|'||md5(indexdef) from pg_indexes where schemaname in ('public','private')
union all
select 'con|'||n.nspname||'.'||c.relname||'|'||con.conname||'|'||con.contype::text||'|'||md5(pg_get_constraintdef(con.oid))
from pg_constraint con join pg_class c on c.oid=con.conrelid join pg_namespace n on n.oid=c.relnamespace
where n.nspname in ('public','private')
union all
-- (مراجعة 101) الأعمدة: النوع + إلزامية القيمة + الافتراضي. البصمة كانت بتغطي
-- الجداول نفسها والقيود، مش شكل الأعمدة — فتغيير نوع عمود أو افتراضي كان بيعدّي.
select 'coldef|'||n.nspname||'.'||c.relname||'.'||a.attname||'|'||
       a.attnum||'|'||format_type(a.atttypid, a.atttypmod)||'|'||a.attnotnull||'|'||
       a.attidentity::text||'|'||a.attgenerated::text||'|'||
       md5(coalesce(pg_get_expr(ad.adbin, ad.adrelid), ''))||'|'||
       md5(coalesce(col_description(c.oid, a.attnum), ''))
from pg_attribute a
join pg_class c on c.oid = a.attrelid
join pg_namespace n on n.oid = c.relnamespace
left join pg_attrdef ad on ad.adrelid = a.attrelid and ad.adnum = a.attnum
where n.nspname in ('public','private') and c.relkind in ('r','p')
  and a.attnum > 0 and not a.attisdropped
union all
-- (مراجعة 101) التعليقات: تعليق على جدول أو دالة أو عمود كان بيعدّي من غير أثر في البصمة.
select 'cmt|rel|'||n.nspname||'.'||c.relname||'|'||md5(coalesce(obj_description(c.oid, 'pg_class'), ''))
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname in ('public','private') and c.relkind in ('r','p','v','m','S')
union all
select 'cmt|fn|'||p.oid::text||'|'||md5(coalesce(obj_description(p.oid, 'pg_proc'), ''))
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','private')
union all
select 'view|'||schemaname||'.'||viewname||'|'||md5(definition) from pg_views where schemaname in ('public','private')
order by 1;
