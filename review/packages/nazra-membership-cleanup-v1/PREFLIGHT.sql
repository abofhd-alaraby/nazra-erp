-- nazra-membership-cleanup-v1 — PREFLIGHT (قراءة فقط)
-- بيطبع الحالة المقاسة كاملة (to_jsonb لكل صف) قبل أي تغيير، عشان أي عمود تاني بقيمة مش افتراضية يبان.
-- أرقام الكتالوج مقاسة الساعة 12:39 و12:56 (Africa/Cairo) — 2026-12-29.

select 'measured_at_cairo' as k, to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI:SS') as v
union all
select 'user_exists', count(*)::text from auth.users where email = 'reviewer@nazra-test.local'
union all
select 'membership_count', count(*)::text from public.user_tenants
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
union all
select 'row_a_' || ut.tenant_id::text, to_jsonb(ut)::text
from public.user_tenants ut
where ut.user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
union all
select 'user_roles_total', count(*)::text from public.user_roles
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
union all
select 'user_roles_on_a0001', count(*)::text from public.user_roles
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
  and tenant_id = 'a0000000-0000-0000-0000-000000000001'
union all
select 'user_roles_on_b0002', count(*)::text from public.user_roles
where user_id = (select id from auth.users where email = 'reviewer@nazra-test.local')
  and tenant_id = 'b0000000-0000-0000-0000-000000000002'
union all
select 'users_in_more_than_one_tenant', count(*)::text from (
  select user_id from public.user_tenants group by user_id having count(*) > 1) d
union all
select 'ledger_exists', (to_regclass('private.membership_cleanup_before') is not null)::text
union all
select 'session_user', current_user::text
order by 1;
