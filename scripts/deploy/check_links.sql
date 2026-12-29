-- scripts/deploy/check_links.sql — فحص الوصلات
--
-- الصنف اللي كل شوية بيكلّفنا عيب: حاجة موجودة ومش موصولة.
-- اتكرر تلات مرات في يوم واحد:
--   * دالة حماية متنقلة ومفيش تريجر بيركّبها        -> الحماية مكتوبة ومش شغالة
--   * دالة بتكتب بـON CONFLICT والفهرس مش موجود     -> بتفشل وقت التشغيل، مش وقت البناء
--   * دالة موزّع ومفيش وظيفة مجدولة بتنادي عليها     -> الأحداث بتتكدس ومحدش بيدري
--
-- الفحص بيشتغل على قاعدة مبنية من الملفات. كل صف = وصلة ناقصة، والبوابة
-- بترمي exception. الاستثناءات المسموحة بتتكتب صريحة في _links.known مع السبب،
-- مش بتتسكت في الكود.

\set ON_ERROR_STOP on

drop schema if exists _links cascade;
create schema _links;

-- ١. كل دالة trigger لازم يكون فيه تريجر بيركّبها
create table _links.missing_trigger as
select p.proname::text as function_name,
       'MISSING_TRIGGER'::text as problem,
       'دالة trigger مفيش ولا تريجر بيركّبها'::text as detail
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.prorettype = 'trigger'::regtype
  and not exists (select 1 from pg_trigger t where t.tgfoid = p.oid and not t.tgisinternal);

-- ٢. كل ON CONFLICT بعمود مستهدف لازم يقابله فهرس فريد بيغطي نفس الأعمدة.
-- المطابقة على نص تعريف الفهرس عشان الأعمدة التعبيرية زي COALESCE(variant_id,...).
-- مطابقة واسعة: بتقبل أي فهرس فريد فيه كل الأعمدة المذكورة. مش بتقبل غياب الفهرس،
-- وده اللي بيهمنا.
create table _links.missing_unique_index as
with fns as (
  select p.proname, p.prosrc
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosrc ~* 'on\s+conflict\s*\('
), parsed as (
  select f.proname,
         lower(regexp_replace(m[1], '^public\.', '')) as table_name,
         string_to_array(regexp_replace(m[2], '\s+', '', 'g'), ',') as cols
  from fns f
  cross join lateral regexp_matches(
    f.prosrc,
    'insert\s+into\s+(?:public\.)?([a-z0-9_]+)[^;]*?on\s+conflict\s*\(([^)]+)\)',
    'gi') as m
), targets as (
  select p.proname,
         p.table_name,
         array_to_string(p.cols, ',') as cols_text,
         lower(trim(both from regexp_replace(c, '^coalesce\(', ''))) as col_name
  from parsed p, unnest(p.cols) c
), clean as (
  select proname, table_name, cols_text,
         lower(trim(both from regexp_replace(regexp_replace(col_name, '\).*$', ''), '::.*$', ''))) as col_name
  from targets
)
select distinct k.proname::text as function_name,
       'MISSING_UNIQUE_INDEX'::text as problem,
       ('ON CONFLICT (' || k.cols_text || ') على ' || k.table_name)::text as detail
from clean k
where not exists (
  select 1
  from pg_index i
  join pg_class c on c.oid = i.indrelid
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relname = k.table_name
    and i.indisunique
    and not exists (
      select 1 from clean k2
      where k2.proname = k.proname and k2.table_name = k.table_name
        and strpos(lower(pg_get_indexdef(i.indexrelid)), k2.col_name) = 0
    )
);

-- ٣. كل وظيفة مجدولة لازم تكون بتنادي دالة موجودة
create table _links.cron_calls_missing_function as
select j.jobname::text as function_name,
       'CRON_MISSING_FUNCTION'::text as problem,
       ('الوظيفة ' || j.jobname || ' بتنادي ' || m[1] || ' وهي مش موجودة')::text as detail
from cron.job j
cross join lateral regexp_matches(j.command, '(?:public\.)?([a-z0-9_]+)\s*\(', 'gi') as m
where not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = m[1]
);

-- الاستثناءات المسموحة: بتتكتب هنا بالاسم والسبب. مفيش استثناء مخفي.
create table _links.known(problem text, function_name text, reason text);
insert into _links.known values
  ('MISSING_TRIGGER', 'auto_assign_default_tenant',
   'كود ميت: الدالة موجودة على لايف كمان ومفيش تريجر بيركّبها. مش عيب تثبيت — بند منفصل.');

create table _links.all_findings as
select 'MISSING_TRIGGER'::text problem, function_name, detail from _links.missing_trigger
union all select 'MISSING_UNIQUE_INDEX', function_name, detail from _links.missing_unique_index
union all select 'CRON_MISSING_FUNCTION', function_name, detail from _links.cron_calls_missing_function;

\echo '--- وصلات ناقصة (بتوقف):'
select a.problem, a.function_name, a.detail
from _links.all_findings a
where not exists (select 1 from _links.known k where k.problem=a.problem and k.function_name=a.function_name)
order by 1,2;

\echo '--- استثناءات معلنة (مش بتوقف):'
select a.problem, a.function_name, k.reason
from _links.all_findings a
join _links.known k on k.problem=a.problem and k.function_name=a.function_name
order by 1,2;

do $gate$
declare _n int;
begin
  select count(*) into _n
  from _links.all_findings a
  where not exists (select 1 from _links.known k where k.problem=a.problem and k.function_name=a.function_name);
  if _n > 0 then
    raise exception 'فحص الوصلات: % وصلة ناقصة', _n;
  end if;
  raise notice 'فحص الوصلات: كل الوصلات موجودة';
end
$gate$;
