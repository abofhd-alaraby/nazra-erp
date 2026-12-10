-- 20261210350000_migration_log_actor.sql · sha256(lines 2..N) = 1f5a50687f2fc2d228de062b4c6d6b156e90dffc71f6ed9e8e96e628f8787491

BEGIN;

alter table public.migration_log
  add column if not exists actor_role   text,
  add column if not exists actor_claim  text,
  add column if not exists actor_source text;

alter table public.migration_log drop constraint if exists migration_log_actor_source_chk;
alter table public.migration_log
  add constraint migration_log_actor_source_chk
  check (actor_source is null or actor_source in ('jwt', 'db_role', 'manual'));

create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();

  -- القيمة الصريحة بتغلب: لو الصف جاي معلّم إنه يدوي، التريجر ميكتبش فوقه.
  if new.actor_source is null then
    new.actor_role  := current_user;
    new.actor_claim := nullif(current_setting('request.jwt.claim.sub', true), '');
    if new.actor_claim is not null then
      new.actor_source := 'jwt';
    else
      new.actor_source := 'db_role';
    end if;
  end if;

  return new;
end;
$function$;

create or replace view public.migration_log_actors as
select id,
       filename,
       file_sha256,
       file_lines,
       environment,
       applied_at,
       applied_by,
       coalesce(actor_role, applied_by)   as actor_role,
       coalesce(actor_source, 'db_role')  as actor_source,
       actor_claim,
       touched_objects,
       note
  from public.migration_log;

do $v$
declare
  n_cols int; n_rows int; legacy_null int; upd_blocked boolean := false; v_role text; v_src text;
begin
  select count(*) into n_cols from information_schema.columns
   where table_schema='public' and table_name='migration_log'
     and column_name in ('actor_role','actor_claim','actor_source');
  raise notice 'VERIFY columns_added=% (المطلوب 3)', n_cols;

  select count(*) into n_rows from public.migration_log;
  select count(*) into legacy_null from public.migration_log where actor_source is null;
  raise notice 'VERIFY rows=% legacy_rows_with_null_actor_source=% (لازم كلهم)', n_rows, legacy_null;

  raise notice 'VERIFY stamp: current_user=% proacl=%',
    current_user,
    (select coalesce(array_to_string(proacl,' '),'<default>') from pg_proc where oid='public.migration_log_stamp()'::regprocedure);

  if n_cols <> 3 then raise exception 'VERIFY: أعمدة الفاعل ناقصة'; end if;
end
$v$;

COMMIT;
