\pset pager off
\pset format unaligned
\pset tuples_only on

\o /home/sandbox/baseline/live/policies.jsonl
select json_build_object('schema',schemaname,'table',tablename,'name',policyname,'permissive',permissive,'roles',roles,'cmd',cmd,'qual',qual,'with_check',with_check)::text
  from pg_policies where schemaname in ('public','private') order by schemaname,tablename,policyname;
\o

\o /home/sandbox/baseline/live/columns.jsonl
select json_build_object('table',c.relname,'attnum',a.attnum,'name',a.attname,'type',format_type(a.atttypid,a.atttypmod),
                         'notnull',a.attnotnull,'default',pg_get_expr(d.adbin,d.adrelid),'identity',a.attidentity,'generated',a.attgenerated)::text
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  join pg_attribute a on a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
  left join pg_attrdef d on d.adrelid=c.oid and d.adnum=a.attnum
 where n.nspname='public' and c.relkind in ('r','p') order by c.relname,a.attnum;
\o

\o /home/sandbox/baseline/live/relflags.jsonl
select json_build_object('table',c.relname,'kind',c.relkind,'rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,'acl',c.relacl::text,'owner',pg_get_userbyid(c.relowner))::text
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relkind in ('r','p','S','v','m') order by c.relname;
\o

\o /home/sandbox/baseline/live/constraints.jsonl
select json_build_object('table',conrelid::regclass::text,'name',conname,'type',contype,'def',pg_get_constraintdef(oid))::text
  from pg_constraint where connamespace='public'::regnamespace order by conrelid::regclass::text,conname;
\o

\o /home/sandbox/baseline/live/indexes.jsonl
select json_build_object('table',tablename,'name',indexname,'def',indexdef)::text
  from pg_indexes where schemaname='public' order by tablename,indexname;
\o

\o /home/sandbox/baseline/live/triggers.jsonl
select json_build_object('table',c.relname,'name',t.tgname,'def',pg_get_triggerdef(t.oid),'enabled',t.tgenabled)::text
  from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and not t.tgisinternal order by c.relname,t.tgname;
\o

\o /home/sandbox/baseline/live/functions.jsonl
select json_build_object('schema',n.nspname,'name',p.proname,'args',pg_get_function_identity_arguments(p.oid),
                         'result',pg_get_function_result(p.oid),'secdef',p.prosecdef,'volatility',p.provolatile,
                         'acl',p.proacl::text,'owner',pg_get_userbyid(p.proowner),
                         'body_md5',md5(pg_get_functiondef(p.oid)),'def',pg_get_functiondef(p.oid))::text
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('public','private') order by n.nspname,p.proname,pg_get_function_identity_arguments(p.oid);
\o

\o /home/sandbox/baseline/live/sequences.jsonl
select json_build_object('name',schemaname||'.'||sequencename,'owner',sequenceowner,'type',data_type,
                         'start',start_value,'min',min_value,'max',max_value,'inc',increment_by,'cache',cache_size,'cycle',cycle,
                         'acl',(select c.relacl::text from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname=schemaname and c.relname=sequencename))::text
  from pg_sequences where schemaname='public' order by 1;
\o

\o /home/sandbox/baseline/live/table_grants.jsonl
select json_build_object('table',table_schema||'.'||table_name,'grantee',grantee,'privilege',privilege_type,'grantable',is_grantable)::text
  from information_schema.role_table_grants where table_schema in ('public','private') order by table_schema, table_name, grantee, privilege_type;
\o

\o /home/sandbox/baseline/live/routine_grants.jsonl
select json_build_object('routine',specific_schema||'.'||routine_name||'('||coalesce((select pg_get_function_identity_arguments(p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=specific_schema and p.proname=routine_name limit 1),'')||')','grantee',grantee,'privilege',privilege_type)::text
  from information_schema.routine_privileges where specific_schema in ('public','private') order by specific_schema, routine_name, grantee, privilege_type;
\o

\o /home/sandbox/baseline/live/default_acl.jsonl
select json_build_object('role',pg_get_userbyid(defaclrole),'schema',coalesce((select nspname from pg_namespace where oid=defaclnamespace),''),'objtype',defaclobjtype,'acl',defaclacl::text)::text
  from pg_default_acl order by pg_get_userbyid(defaclrole), defaclnamespace, defaclobjtype;
\o

\o /home/sandbox/baseline/live/schema_grants.jsonl
select json_build_object('schema',nspname,'acl',nspacl::text)::text from pg_namespace where nspname in ('public','private','auth','storage','extensions') order by 1;
\o

\o /home/sandbox/baseline/live/types.jsonl
select json_build_object('schema',n.nspname,'name',t.typname,'kind',t.typtype,'labels',(select array_agg(e.enumlabel order by e.enumsortorder) from pg_enum e where e.enumtypid=t.oid))::text
  from pg_type t join pg_namespace n on n.oid=t.typnamespace
 where n.nspname in ('public','private') and t.typtype in ('e','c','d') order by n.nspname, t.typname;
\o

\o /home/sandbox/baseline/live/counts.txt
select 'policies', count(*) from pg_policies where schemaname in ('public','private')
union all select 'public_tables', count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r'
union all select 'public_functions', count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
union all select 'private_functions', count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='private'
union all select 'sequences', count(*) from pg_sequences where schemaname='public'
union all select 'triggers', count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and not t.tgisinternal
union all select 'indexes', count(*) from pg_indexes where schemaname='public'
union all select 'constraints', count(*) from pg_constraint where connamespace='public'::regnamespace;
\o
