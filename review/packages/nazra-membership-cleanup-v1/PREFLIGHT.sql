-- nazra-membership-cleanup-v1 — PREFLIGHT (قراءة فقط، صفر كتابة)
-- ============================================================================
-- بيطبع كل ما الحزمة بتعتمد عليه، قبل أي تنفيذ، عشان التنفيذ يبقى على حالة متحقق منها مش على افتراض.
-- لحظة القياس المرجعية اللي الحزمة اتبنت عليها: 2026-12-29 12:39 و12:56 و13:45 (Africa/Cairo).
--
-- بيغطي البنود الخمسة اللي طلبها المراجع في الـPREFLIGHT:
--   1) وجود فهرس الافتراضية بالاسم + تعريفه.
--   2) وجود كائني حارس الشركة (التريجرين اللي بيشتغلوا عند إنشاء شركة/عضوية) وحالتهم.
--   3) قابلية دور التشغيل على create schema / create table في private.
--   4) وجود تريجر التدقيق وقابلية الكتابة في activity_logs.
--   5) وجود لقطة سابقة لنفس العضوية (وعددها) — عشان ما نكتبش فوق لقطة قديمة.
--   + ربط المخرج ببصمة الملف اللي هيتنفّذ: بيطبع sha256 المتوقع للميجريشن، والـMIGRATION بيحمل نفس
--     الثابت ويسجّله في الدفتر. المقارنة النهائية بسطر واحد عند المشغّل:
--       sha256sum MIGRATION_nazra_membership_cleanup_v1.sql
--     لو الرقم اللي طبع هنا مش هو، متكملش.
-- ============================================================================

select 'measured_at_cairo' as k, to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI:SS') as v
union all
select 'session_user', current_user::text
union all
select 'session_rolsuper', (select rolsuper::text from pg_roles where rolname = current_user)
union all
select 'expected_migration_sha256', '2cfe1564dcbe2a7c4605b09f8dde45d40c9acace878be412e4d024e65570ae6c'

-- ١) الحساب: عدد صفوف auth.users بالإيميل (لازم ١ بالظبط — مفيش قراءة بلا عدّاد)
union all
select 'auth_users_with_email', count(*)::text from auth.users where email = 'reviewer@nazra-test.local'
union all
select 'auth_users_with_email_distinct_ids', count(distinct id)::text from auth.users where email = 'reviewer@nazra-test.local'

-- ٢) العضويات الحالية كاملة
union all
select 'membership_count', count(*)::text from public.user_tenants
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
union all
select 'membership_row_' || ut.tenant_id::text, to_jsonb(ut)::text
from public.user_tenants ut
where ut.user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')

-- ٣) فهرس الافتراضية بالاسم + تعريفه
union all
select 'index_one_default_exists', (to_regclass('public.user_tenants_one_default_per_user') is not null)::text
union all
select 'index_one_default_def', coalesce(pg_get_indexdef(to_regclass('public.user_tenants_one_default_per_user')), 'MISSING')

-- ٤) كائني حارس الشركة + تريجرات التدقيق على الجدولين
union all
select 'guard_seed_fiscal_periods',
  (select count(*)::text from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='tenants' and t.tgname='trg_tenants_seed_fiscal_periods' and t.tgenabled='O')
union all
select 'guard_set_tenant_id_default',
  (select count(*)::text from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='user_tenants' and t.tgname='set_tenant_id_default' and t.tgenabled='O')
union all
select 'audit_trg_user_tenants',
  (select count(*)::text from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='user_tenants' and t.tgname='audit_user_tenants_changes' and t.tgenabled='O')
union all
select 'audit_trg_tenants',
  (select count(*)::text from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='tenants' and t.tgname='audit_tenants_changes' and t.tgenabled='O')

-- ٥) private: وجود + صلاحية الإنشاء
union all
select 'private_schema_exists', exists(select 1 from pg_namespace where nspname='private')::text
union all
select 'private_create_priv', case when exists(select 1 from pg_namespace where nspname='private')
  then has_schema_privilege(current_user,'private','CREATE')::text else 'n/a (schema missing)' end
union all
select 'db_create_priv', has_database_privilege(current_user, current_database(), 'CREATE')::text

-- ٦) activity_logs: وجود + صلاحية الكتابة
union all
select 'activity_logs_exists', (to_regclass('public.activity_logs') is not null)::text
union all
select 'activity_logs_insert_priv', case when to_regclass('public.activity_logs') is null then 'n/a'
  else has_table_privilege(current_user,'public.activity_logs','INSERT')::text end

-- ٧) لقطة سابقة لنفس العضوية
union all
select 'ledger_table_exists', (to_regclass('private.membership_cleanup_before') is not null)::text
union all
-- العد جوّه query_to_xml عشان الجدول يتفسّر وقت التنفيذ مش وقت التخطيط.
-- لو الدفتر مش موجود، الاستعلام كله بيفضل شغال ويرجّع n/a — مش rc=3.
select 'existing_snapshots_for_this_membership',
  case when to_regclass('private.membership_cleanup_before') is null then 'n/a (ledger table missing)'
  else coalesce(
    (xpath('/row/c/text()', query_to_xml(
      $q$select count(*) as c from private.membership_cleanup_before b
         where b.snapshot->>'user_id' = (select id::text from auth.users where email = 'reviewer@nazra-test.local')
           and b.snapshot->>'tenant_id' = 'a0000000-0000-0000-0000-000000000001'$q$,
      false, true, '')))[1]::text,
    'n/a') end

-- ٨) باقي الحالة اللي البوابة بتفحصها
union all
select 'user_roles_total', count(*)::text from public.user_roles
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
union all
select 'users_in_more_than_one_tenant', count(*)::text from (
  select user_id from public.user_tenants group by user_id having count(*) > 1) d
order by 1;
