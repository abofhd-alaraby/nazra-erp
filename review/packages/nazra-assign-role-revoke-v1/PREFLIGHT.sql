-- nazra-assign-role-revoke-v1 — PREFLIGHT (قراءة فقط)
-- بيطبع حالة منح التنفيذ على public.assign_new_user_role قبل السحب: proacl الصريح، والـACL الفعّال،
-- وصلاحية كل دور، ومالك الدالة (اللي بيحدد هل التريجر هيفضل شغال بعد السحب).
-- أرقام الكتالوج مقاسة الساعة 13:06 (Africa/Cairo) — 2026-12-29.

select 'measured_at_cairo' as k, to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI:SS') as v
union all
select 'signature', p.oid::regprocedure::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'prosecdef', p.prosecdef::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'owner', pg_get_userbyid(p.proowner)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'proacl_raw', coalesce(p.proacl::text, 'NULL (default: owner + PUBLIC EXECUTE)')
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'acl_effective_' || a.grantee::regrole::text, a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
from pg_proc p join pg_namespace n on n.oid=p.pronamespace,
     aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'exec_authenticated', has_function_privilege('authenticated', p.oid, 'EXECUTE')::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'exec_anon', has_function_privilege('anon', p.oid, 'EXECUTE')::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'exec_owner_postgres', has_function_privilege('postgres', p.oid, 'EXECUTE')::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname='assign_new_user_role'
union all
select 'ledger_exists', (to_regclass('private.fn_exec_acl_before') is not null)::text
union all
select 'session_user', current_user::text
order by 1;
