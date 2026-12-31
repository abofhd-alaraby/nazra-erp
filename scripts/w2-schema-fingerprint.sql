-- ============================================================================
-- W2 · بصمة مخطط قابلة لإعادة الإنتاج (public + private)
-- الاستخدام:  psql "$DB" -X -At -f scripts/w2-schema-fingerprint.sql | sort
-- الغرض: مقارنة «قبل» و«بعد» و«بعد التراجع» بنفس السطور. كل سطر: نوع|مفتاح|قيمة.
-- السطور المغطّاة: الدوال (التعريف + prosecdef + proconfig) · المنح (بالتوقيع
-- الكامل + grantee + privilege) · السياسات (qual/with_check/roles) · الجداول
-- (علَم RLS) · المشغّلات (الحالة). أي فرق في التراجع = سطر زيادة أو ناقص.
-- ============================================================================
select 'fn|'||p.oid::regprocedure::text||'|'||md5(coalesce(p.prosrc,''))||'|'||p.prosecdef||'|'||coalesce(array_to_string(p.proconfig,','),'')
from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')
union all
select 'acl|'||p.oid::regprocedure::text||'|'||case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end||'|'||a.privilege_type
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f',p.proowner))) a on true
where n.nspname in ('public','private')
union all
select 'pol|'||schemaname||'.'||tablename||'.'||policyname||'|'||cmd||'|'||coalesce(qual,'')||'|'||coalesce(with_check,'')||'|'||array_to_string(roles,',')
from pg_policies where schemaname in ('public','private')
union all
select 'rel|'||n.nspname||'.'||c.relname||'|'||c.relrowsecurity||'|'||c.relforcerowsecurity
from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private') and c.relkind='r'
union all
select 'trg|'||n.nspname||'.'||c.relname||'|'||t.tgname||'|'||t.tgenabled::text
from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
where not t.tgisinternal and n.nspname in ('public','private')
order by 1;
