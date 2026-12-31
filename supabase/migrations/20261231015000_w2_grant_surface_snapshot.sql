-- ============================================================================
-- W2-06 · بصمة سطح المنح: عشان فرق «الحيّة أضيق من المستودع» يبقى مقيس بالاسم
-- ----------------------------------------------------------------------------
-- البند: ١٧ دالة على المنشورة أضيق من المستودع في صلاحياتها؛ النشر من المستودع
--   بيرجّعهم أوسع. البصمة الحالية للكتالوج (AUD-8-400) مش بتشوف proacl/relacl،
--   فأي حزمة بتغيّر منح بس بتطلع «ما اتغيرتش».
-- الحل: دالة واحدة بترجّع سطح المنح كامل (مين ينفّذ إيه، وهل الدالة بتكتب،
--   وهل هي definer). المقارنة بين بيئتين = فرق سطرين، والأسماء بتطلع بالاسم.
-- التشغيل: scripts/w2-grant-diff.sh <db_a_url> <db_b_url>
-- تراجع: supabase/rollbacks/20261231015000_w2_grant_surface_snapshot_rollback.sql
-- ============================================================================
create or replace function public.security_grant_snapshot()
returns table (
  schema_name text,
  function_name text,
  signature text,
  authenticated_exec boolean,
  anon_exec boolean,
  service_role_exec boolean,
  writes boolean,
  is_definer boolean
)
language sql
stable
security definer
set search_path to 'pg_catalog', 'public', 'private'
as $function$
  select n.nspname::text,
         p.proname::text,
         p.oid::regprocedure::text,
         has_function_privilege('authenticated', p.oid, 'EXECUTE'),
         has_function_privilege('anon', p.oid, 'EXECUTE'),
         has_function_privilege('service_role', p.oid, 'EXECUTE'),
         pg_get_functiondef(p.oid) ~* '(insert\s+into|update\s+[a-z_."]+\s+set|delete\s+from|truncate\s)',
         p.prosecdef
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prokind = 'f'
$function$;

revoke all on function public.security_grant_snapshot() from public, anon, authenticated;
grant execute on function public.security_grant_snapshot() to service_role;

do $$
begin
  if has_function_privilege('authenticated', 'public.security_grant_snapshot()', 'EXECUTE') then
    raise exception 'W2-06 فشل التحقق: بصمة المنح متاحة للمستخدم';
  end if;
end $$;
