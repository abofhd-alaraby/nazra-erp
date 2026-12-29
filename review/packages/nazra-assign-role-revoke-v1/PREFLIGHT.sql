-- nazra-assign-role-revoke-v1 — PREFLIGHT (قراءة فقط)
-- بيطبع حالة منح التنفيذ على public.assign_new_user_role قبل السحب: proacl الصريح، والـACL الفعّال،
-- والأدوار اللي عندها EXECUTE الفعّالة (بالميراث)، وصلاحية كل دور، ومالك الدالة (اللي بيحدد هل
-- التريجر هيفضل شغال بعد السحب).
-- أرقام الكتالوج مقاسة الساعة 13:06 (Africa/Cairo) — 2026-12-29.
--
-- مراجعة مساعد الشريك (2026-12-29):
--   البند ٢: الدالة بتتحدد بالهوية بـto_regprocedure بالتوقيع الكامل، وكل الصفوف بتقرأ من oid واحد.
--     مفيش فلتر بالاسم، ومفيش مقارنة على نص مرسوم بيعتمد على مسار الجلسة.
--   البند ١: بيطبع صف exec_roles_effective = الأدوار غير الفائقة اللي عندها EXECUTE فعّالة (بالميراث)،
--     وصف exec_roles_allowed = {المالك لو مش فائق، service_role}، وصف exec_roles_superusers للأدوار
--     الفائقة (خارج الـACL) — المقارنة بين effective و allowed هي شرط التوقف.
--   البندان ٣ و٤: بيطبع prosecdef ومالك handle_new_user، وعدد الدوال بالاسم في public، ومالك
--     schema private ومالك الدفتر وصلاحيات أدوار التطبيق عليه. قراءة من الكتالوج فقط، مش من الدفتر.

with f as (
  select to_regprocedure('public.assign_new_user_role(uuid,uuid,boolean)') as fn
)
select 'measured_at_cairo' as k, to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI:SS') as v
from f
union all
select 'signature', coalesce(f.fn::text, 'MISSING (to_regprocedure NULL)')
from f
union all
select 'prosecdef', p.prosecdef::text
from f join pg_proc p on p.oid = f.fn
union all
select 'owner', pg_get_userbyid(p.proowner)
from f join pg_proc p on p.oid = f.fn
union all
select 'proacl_raw', coalesce(p.proacl::text, 'NULL (default: owner + PUBLIC EXECUTE)')
from f join pg_proc p on p.oid = f.fn
union all
select 'acl_effective_' || a.grantee::regrole::text,
       a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
from f join pg_proc p on p.oid = f.fn,
     aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
union all
select 'exec_roles_effective',
       case when f.fn is null then 'MISSING (to_regprocedure NULL)'
            else coalesce((select string_agg(r.rolname, ', ' order by r.rolname)
                           from pg_roles r
                           where not r.rolsuper
                             and has_function_privilege(r.oid, f.fn, 'EXECUTE')),
                          '(none)')
       end
from f
union all
select 'exec_roles_superusers',
       coalesce((select string_agg(r.rolname, ', ' order by r.rolname)
                 from pg_roles r where r.rolsuper),
                '(none)')
from f
union all
select 'exec_roles_allowed',
       case when f.fn is null then 'MISSING (to_regprocedure NULL)'
            else coalesce((select string_agg(distinct s.n, ', ' order by s.n)
                           from (select 'service_role'::text as n
                                 union all
                                 select r.rolname from pg_roles r
                                 join pg_proc p on p.oid = f.fn
                                 where r.oid = p.proowner and not r.rolsuper) s),
                          '(none)')
       end
from f
union all
select 'exec_authenticated', has_function_privilege('authenticated', f.fn, 'EXECUTE')::text
from f where f.fn is not null
union all
select 'exec_anon', has_function_privilege('anon', f.fn, 'EXECUTE')::text
from f where f.fn is not null
union all
select 'exec_owner_postgres', has_function_privilege('postgres', f.fn, 'EXECUTE')::text
from f where f.fn is not null
union all
select 'exec_service_role', has_function_privilege('service_role', f.fn, 'EXECUTE')::text
from f where f.fn is not null
union all
select 'ledger_exists', (to_regclass('private.fn_exec_acl_before') is not null)::text
union all
select 'assign_role_overloads',
       (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.proname = 'assign_new_user_role')
union all
select 'hnu_count',
       (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.proname = 'handle_new_user')
union all
select 'hnu_prosecdef',
       coalesce((select p.prosecdef::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'handle_new_user'), 'MISSING')
union all
select 'hnu_owner',
       coalesce((select pg_get_userbyid(p.proowner) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'handle_new_user'), 'MISSING')
union all
select 'hnu_calls_assign_role',
       coalesce((select (p.prosrc ~ '\massign_new_user_role\M\s*\(')::text
                 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'handle_new_user'),
                'MISSING')
union all
select 'schema_private_owner',
       coalesce((select pg_get_userbyid(n.nspowner) from pg_namespace n where n.nspname = 'private'),
                'MISSING (schema absent)')
union all
select 'ledger_owner',
       coalesce((select pg_get_userbyid(c.relowner) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                 where n.nspname = 'private' and c.relname = 'fn_exec_acl_before'),
                'MISSING (table absent)')
union all
select 'ledger_app_privileges',
       coalesce((select string_agg(a.grantee::regrole::text || ':' || a.privilege_type, ', ' order by 1)
                 from pg_class c join pg_namespace n on n.oid = c.relnamespace,
                      aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                 where n.nspname = 'private' and c.relname = 'fn_exec_acl_before'
                   and a.grantee in (0, 'anon'::regrole, 'authenticated'::regrole, 'service_role'::regrole)),
                'none')
union all
select 'session_user', current_user::text
order by 1;
