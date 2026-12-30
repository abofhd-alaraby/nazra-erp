-- 20261229021000_revoke_truncate_preflight.sql
-- ============================================================================
-- preflight لحزمة سحب TRUNCATE. **قراءة فقط**: مفيش revoke ولا grant ولا DDL.
-- بيتشغّل على القاعدة الهدف *قبل* الميجريشن، وبيسجّل «قبل» بالظبط بالمسندات
-- اللي الميجريشن بيعتمد عليها، عشان الفرق بين «قبل» و«بعد» يبقى مقاس مش موصوف.
--
-- **مدى السحب هو `relkind in ('r','p','v','m','f')`** — ده اللي
-- `revoke ... on all tables in schema public` بيغطيه فعليًا. الفحص النهائي في
-- الميجريشن على نفس المدى بالحرف، وسجل الرجوع كمان. الأرقام هنا معروضة
-- بالمسندين (جداول أساسية `r` لوحده، وكل الأنواع) عشان محدش يقارن رقم برقم
-- من مسند تاني — **والمسند الملزم هو مدى السحب.**
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

-- ١) الصورة الكاملة: كل كائن × دور، ومين عنده TRUNCATE دلوقتي.
select
  c.relkind,
  case c.relkind when 'r' then 'table' when 'p' then 'partitioned table'
                 when 'v' then 'view'  when 'm' then 'matview'
                 when 'f' then 'foreign table' else c.relkind::text end as kind,
  count(*)                                                        as objects,
  count(*) filter (where has_table_privilege('authenticated', c.oid, 'TRUNCATE')) as auth_has_truncate,
  count(*) filter (where has_table_privilege('anon',          c.oid, 'TRUNCATE')) as anon_has_truncate
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind in ('r','p','v','m','f')
group by c.relkind
order by c.relkind;

-- ٢) الأرقام اللي الميجريشن بيتحقق منها في الآخر — نفس المسند بالظبط.
select
  count(*) filter (where c.relkind = 'r')                                        as base_tables,
  count(*) filter (where c.relkind = 'r' and has_table_privilege('authenticated', c.oid, 'TRUNCATE')) as base_tables_auth_truncate,
  count(*) filter (where c.relkind = 'r' and has_table_privilege('anon',          c.oid, 'TRUNCATE')) as base_tables_anon_truncate,
  count(*) filter (where c.relkind in ('r','p','v','m','f') and has_table_privilege('authenticated', c.oid, 'TRUNCATE')) as any_kind_auth_truncate,
  count(*) filter (where c.relkind in ('r','p','v','m','f') and has_table_privilege('anon',          c.oid, 'TRUNCATE')) as any_kind_anon_truncate
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind in ('r','p','v','m','f');

-- ٣) الجداول اللي هتتأثر بالاسم — عشان المراجعة تشوف قايمة مش رقم.
select c.relname,
       has_table_privilege('authenticated', c.oid, 'TRUNCATE') as auth_can_truncate,
       has_table_privilege('anon',          c.oid, 'TRUNCATE') as anon_can_truncate,
       pg_get_userbyid(c.relowner)                             as owner
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind in ('r','p','v','m','f')
  and (has_table_privilege('authenticated', c.oid, 'TRUNCATE')
    or has_table_privilege('anon',          c.oid, 'TRUNCATE'))
order by c.relname;

-- ٤) default privileges — المصدر اللي بيخلي الجداول الجديدة ترجع بالصلاحية.
--    لاحظ: `supabase_admin` هو مالك السكيما في مشروع Supabase، و`postgres`
--    مش عضو فيه، فالميجريشن مش قادر يعدّل الـdefault بتاعه — وده مسجّل في
--    الميجريشن نفسه كحد معروف. السطر ده بيوريك الحالة قبل.
select pg_get_userbyid(d.defaclrole) as grantor,
       d.defaclobjtype               as objtype,
       array_to_string(d.defaclacl, ' ') as acl,
       array_to_string(d.defaclacl, ' ') ~ '(authenticated|anon)=[a-zA-Z]*D' as grants_truncate
from pg_default_acl d
join pg_namespace n on n.oid = d.defaclnamespace
where n.nspname = 'public'
order by 1, 2;

-- ٥) ملخص في سطر واحد للتقارير.
do $pf$
declare
  _auth int; _anon int; _tables int;
begin
  select count(*) filter (where has_table_privilege('authenticated', c.oid, 'TRUNCATE')),
         count(*) filter (where has_table_privilege('anon',          c.oid, 'TRUNCATE')),
         count(*)
    into _auth, _anon, _tables
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r','p','v','m','f');
  raise notice 'PREFLIGHT truncate: % جدول · authenticated=% · anon=% (متوقع بعد الميجريشن: 0 و0)', _tables, _auth, _anon;
end
$pf$;
