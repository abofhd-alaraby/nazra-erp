-- Read-only. Run before and after the migration and diff the two outputs.
-- Expected difference: exactly one added line (the function save_user_permission_changes). Nothing else.
select 'table' as kind, c.relname as name, md5(string_agg(a.attname || a.atttypid::text || a.attnotnull::text, ',' order by a.attnum)) as fingerprint
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where n.nspname = 'public' and c.relkind in ('r','p','v','m') group by c.relname
union all
select 'function', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid))
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
union all
select 'policy', schemaname || '.' || tablename || '.' || policyname, md5(coalesce(qual,'') || coalesce(with_check,'') || cmd || permissive || roles::text)
  from pg_policies where schemaname = 'public'
union all
select 'trigger', c.relname || '.' || t.tgname, md5(pg_get_triggerdef(t.oid))
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and not t.tgisinternal
union all
select 'index', schemaname || '.' || indexname, md5(indexdef) from pg_indexes where schemaname = 'public'
union all
select 'grant', routine_name || ':' || grantee || ':' || privilege_type, '' from information_schema.routine_privileges where routine_schema = 'public'
order by 1, 2;
