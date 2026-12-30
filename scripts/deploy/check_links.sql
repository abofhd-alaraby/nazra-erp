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


-- ٤. عمود حالة يقدر العميل يكتبه ومفيش تريجر بيمسكه.
--    الشرط الحقيقي مش «فيه عمود status»، هو: عميل عادي يقدر يوصله ويكتبه؟
--    يعني: جدول عليه سياسة UPDATE لـauthenticated + GRANT على العمود + مفيش
--    تريجر بيفحص العمود. ده بالظبط شكل ثقب `expenses` قبل ما يتقفل.
create table _links.status_without_enforcement as
with st as (
  select c.oid as relid, c.relname as table_name, a.attname as col, a.attnum
  from pg_attribute a
  join pg_class c on c.oid = a.attrelid
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
    and a.attnum > 0 and not a.attisdropped
    and a.attname in ('status','approval_status','posting_status','state')
), client_writable as (
  select distinct st.relid, st.col
  from st
  where exists (
      select 1 from pg_policies pol
      where pol.schemaname = 'public' and pol.tablename = st.table_name
        and pol.cmd in ('UPDATE','ALL')
        and 'authenticated' = any(pol.roles)
    )
    and exists (
      select 1 from information_schema.column_privileges cp
      where cp.table_schema = 'public' and cp.table_name = st.table_name
        and cp.column_name = st.col and cp.grantee = 'authenticated'
        and cp.privilege_type = 'UPDATE'
    )
), enforced as (
  select distinct t.tgrelid as relid, st.col
  from pg_trigger t
  join pg_proc p on p.oid = t.tgfoid
  join st on st.relid = t.tgrelid
  where not t.tgisinternal
    and p.prosrc ilike '%' || st.col || '%'
)
select cw.table_name::text as function_name,
       'STATUS_WITHOUT_ENFORCEMENT'::text as problem,
       ('العميل عنده UPDATE على ' || cw.col || ' ومفيش تريجر بيمسك الحالة')::text as detail
from (select distinct st.table_name, st.col from client_writable cw join st on st.relid = cw.relid and st.col = cw.col) cw
where not exists (
  select 1 from enforced e
  join st s2 on s2.relid = e.relid and s2.col = e.col
  where s2.table_name = cw.table_name and s2.col = cw.col
);


-- ٥. عمود عليه DEFAULT وفيه تريجر BEFORE INSERT بيكتب عليه = تعارض داخلي.
--    الـdefault بيكسب، والتريجر بيدوّر على قيمة مش هتيجي، فبيسيبها ومش بيعمل
--    حاجة. ده مش «ناقص» — ده «موجود ومتعارض مع نفسه»، والفحص اللي بيدوّر على
--    الناقص مش هيمسكه أبدًا.
create table _links.default_masks_trigger as
with defs as (
  select c.relname as table_name, a.attname as col, pg_get_expr(d.adbin, d.adrelid) as default_expr
  from pg_attrdef d
  join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
  join pg_class c on c.oid = d.adrelid
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
), bi as (
  select c.relname as table_name, t.tgname, p.proname, p.prosrc,
         pg_get_triggerdef(t.oid) as tgdef
  from pg_trigger t
  join pg_class c on c.oid = t.tgrelid
  join pg_proc p on p.oid = t.tgfoid
  where not t.tgisinternal and (t.tgtype & 2) = 2   -- BEFORE
    and (t.tgtype & 4) = 4                            -- INSERT
)
select d.table_name::text as function_name,
       'DEFAULT_MASKS_TRIGGER'::text as problem,
       ('العمود ' || d.col || ' عليه default ' || left(d.default_expr, 60)
        || ' والتريجر ' || bi.tgname || ' بيكتب عليه')::text as detail
from defs d
join bi on bi.table_name = d.table_name
        and d.col not in ('id','created_at','updated_at')
        -- الـdefault اللي بيولّد قيمة (رقم مستند) هو اللي بيتعارض مع تريجر
        -- بيرقّم. default ثابت أو get_current_tenant() مش من الصنف ده.
        and d.default_expr ~* '(nextval|next_doc_number|to_char|lpad|\|\|)'
        -- العمود ممكن ييجي من TG_ARGV في تعريف التريجر مش من جسم الدالة
        and (bi.tgdef ilike '%''' || d.col || '''%'
             or bi.prosrc ilike '%new.' || d.col || '%'
             or bi.prosrc ilike '%''' || d.col || '''%');


-- ٦. دالة بترجّع success:true ومفيش فيها raise خالص = مسار الفشل بيسكت.
--    الفشل بيترجع كنجاح، واللي بينادي مش بيعرف إن حاجة ماحصلتش.
--    الشرط: فيها 'success', true  و  مفيش raise exception في الجسم.
create table _links.silent_success as
select p.proname::text as function_name,
       'SILENT_SUCCESS'::text as problem,
       'بترجّع success:true ومفيش raise exception في الجسم — الفشل بيرجع نجاح'::text as detail
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.prosrc ~* '''success''\s*,\s*true'
  and p.prosrc !~* 'raise\s+(exception|warning)';

-- الاستثناءات المسموحة: بتتكتب هنا بالاسم والسبب. مفيش استثناء مخفي.
create table _links.known(problem text, function_name text, reason text);
insert into _links.known values
  ('MISSING_TRIGGER', 'auto_assign_default_tenant',
   'كود ميت: الدالة موجودة على لايف كمان ومفيش تريجر بيركّبها. مش عيب تثبيت — بند منفصل رقم ٤.'),
  ('SILENT_SUCCESS', 'create_journal_for_delivery_note', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'create_journal_for_goods_receipt', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'create_journal_for_invoice', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'create_journal_for_payment', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'create_journal_for_purchase_invoice', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'create_journal_for_supplier_payment', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'nz_dispatch_events', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'reverse_journal_for_credit_note', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' ),
  ('SILENT_SUCCESS', 'reverse_stock_for_credit_note', 'بند قديم في السجل: الفشل بيرجع success:true. محتاج إصلاح منفصل — تغيير مسار خطأ على مسار فلوس.' );

create table _links.all_findings as
select 'MISSING_TRIGGER'::text problem, function_name, detail from _links.missing_trigger
union all select 'MISSING_UNIQUE_INDEX', function_name, detail from _links.missing_unique_index
union all select 'CRON_MISSING_FUNCTION', function_name, detail from _links.cron_calls_missing_function
union all select 'STATUS_WITHOUT_ENFORCEMENT', function_name, detail from _links.status_without_enforcement
union all select 'DEFAULT_MASKS_TRIGGER', function_name, detail from _links.default_masks_trigger
union all select 'SILENT_SUCCESS', function_name, detail from _links.silent_success;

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
