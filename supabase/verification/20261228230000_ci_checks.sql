-- 20261228230000_ci_checks.sql
-- Three checks that must run in CI on every build, not inside a bundle.
--
-- A guard that lives inside a bundle stops the mistake once, while someone is
-- watching that bundle. These are the ones that keep working after everyone
-- forgets. Each query returns rows ONLY when something is wrong, so the runner
-- can fail on "any row returned".
--
--   check 1  search_path hijack surface : SECURITY DEFINER functions whose
--            search_path is missing or does not end with pg_temp, AND whose body
--            reads ANY relation by an unqualified name - every schema, because
--            pg_temp is searched before pg_catalog. Must be zero.
--   check 2  definer RPC without an external test : SECURITY DEFINER functions
--            callable by authenticated/anon. Reported, not failed — a function
--            reachable from the API needs a test that calls it, not just a
--            catalog check.
--   check 3  unprovisioned chart of accounts : any chart_of_accounts row with
--            tenant_id IS NULL. Must be zero on any deployed database; a fresh
--            install must provision its chart before it is called deployed.

\echo '--- check 1: search_path hijack surface (must return zero rows) ---'
-- ============================================================================
-- check 1 (مصحّح) — سطح خطف search_path
-- بيختلف عن النسخة الأصلية في تلات حاجات، كلها من عيب اتلقى فعلًا:
-- ١) العلاقات بقت من كل المخططات، مش من public/private بس.
--    السبب: pg_temp بيتدوّر **قبل pg_catalog** للعلاقات. فدالة SECURITY DEFINER
--    بتقرا `from pg_proc` بلا تأهيل قابلة للخطف زيها زي `from customers`.
--    الحالة الحقيقية: activity_logs_append_only وaudit_trail_append_only —
--    الدالتين اللي بيمنعوا مسح سجل التدقيق — بيقروا pg_proc وpg_class بلا
--    تأهيل. النسخة الأصلية رجّعت صفر عليهم وهي مش شايفة المشكلة.
-- ٢) التعليقات بتتشال قبل المطابقة. تعليق بيذكر `from customers` كان بيطلّع
--    صف، والفحص الأحمر الدايم بيتم تجاهله.
-- ٣) المطابقة بحدود كلمة على اسم العلاقة، مش substring.
-- بيرجّع صفوف بس لما يكون فيه عيب ⇒ الـCI بيفشل على "أي صف رجع".
-- ============================================================================

with rels as (
  select distinct c.relname
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
   where c.relkind in ('r','v','m','p','f')
     and n.nspname not in ('information_schema')
     and n.nspname not like 'pg_toast%'
     and n.nspname not like 'pg_temp%'
), secdef as (
  select p.oid, p.proname, p.proconfig,
         -- شيل التعليقات: -- لآخر السطر، و/* ... */
         regexp_replace(
           regexp_replace(p.prosrc, '--[^\n]*', '', 'g'),
           '/\*.*?\*/', '', 'gs') as body
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public','private') and p.prosecdef
)
select s.proname,
       coalesce(array_to_string(s.proconfig, '|'), '(none)') as proconfig,
       (select r.relname
          from rels r
         where s.body ~* ('\m(from|join|into|update|delete[[:space:]]+from|truncate|lock[[:space:]]+table)[[:space:]]+'
                          || r.relname || '\M')
         order by length(r.relname) desc
         limit 1) as first_unqualified_relation
  from secdef s
 where not exists (
         select 1 from unnest(coalesce(s.proconfig, array[]::text[])) cfg
          where cfg like 'search_path=%'
            and trim(split_part(cfg, '=', 2)) ~ '(^|,)\s*pg_temp\s*$'
       )
   and exists (
         select 1 from rels r
          where s.body ~* ('\m(from|join|into|update|delete[[:space:]]+from|truncate|lock[[:space:]]+table)[[:space:]]+'
                           || r.relname || '\M')
       )
 order by 1;

\echo '--- check 2: definer functions reachable from the API (report) ---'
select p.proname,
       p.prorettype::regtype::text as returns,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_can,
       has_function_privilege('anon', p.oid, 'EXECUTE') as anon_can
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prosecdef
   and (has_function_privilege('authenticated', p.oid, 'EXECUTE')
        or has_function_privilege('anon', p.oid, 'EXECUTE'))
 order by 1;

\echo '--- check 3: chart of accounts rows with no tenant (must return zero) ---'
select count(*) as unprovisioned_chart_rows
  from public.chart_of_accounts
 where tenant_id is null
having count(*) > 0;
