\pset tuples_only on
\pset format unaligned
select '=== ' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
       || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public'
   and p.proname in ('check_financial_limit','get_current_tenant','has_role','has_any_role',
                     'platform_tenants_overview','is_platform_admin','is_platform_owner')
 order by 1;
