-- 20261210350000_migration_log_actor.sql · sha256(lines 2..N) = baecfcc7c3b52a7ace33cbcb59c068bd6926a80c3cd3d437b88d4a415dbe04db

BEGIN;

alter table public.migration_log
  add column if not exists actor_role              text,
  add column if not exists actor_claim_unverified  text,
  add column if not exists actor_source            text;

comment on column public.migration_log.actor_role is
  'الدور الفعلي من القاعدة (current_user) — القيمة المعتمدة في المراجعة.';
comment on column public.migration_log.actor_claim_unverified is
  'sub من الـJWT: قيمة جاية من العميل، مش متحقق منها، ومتعتمدش عليها في أي مراجعة.';
comment on column public.migration_log.actor_source is
  'db_role (متحقق من القاعدة) | jwt_claim_unverified (من العميل) | manual.';

alter table public.migration_log drop constraint if exists migration_log_actor_source_chk;
alter table public.migration_log
  add constraint migration_log_actor_source_chk
  check (actor_source is null or actor_source in ('db_role', 'jwt_claim_unverified', 'manual'));

create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();

  -- القيمة الصريحة بتغلب: صف معلّم يدوي التريجر ميكتبش فوقه.
  if new.actor_source is null then
    new.actor_role := current_user;
    new.actor_claim_unverified := nullif(current_setting('request.jwt.claim.sub', true), '');
    if new.actor_claim_unverified is not null then
      new.actor_source := 'jwt_claim_unverified';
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
       coalesce(actor_role, applied_by)  as actor_role,
       coalesce(actor_source, 'db_role') as actor_source,
       actor_claim_unverified,
       touched_objects,
       note
  from public.migration_log;

do $v$
declare
  n_cols int; n_rows int; legacy_null int; n_comments int;
begin
  select count(*) into n_cols from information_schema.columns
   where table_schema='public' and table_name='migration_log'
     and column_name in ('actor_role','actor_claim_unverified','actor_source');
  select count(*) into n_comments from pg_description d
    join pg_class c on c.oid=d.objoid
   where c.relname='migration_log' and d.objsubid>0
     and d.description ilike '%متحقق%' or (c.relname='migration_log' and d.objsubid>0 and d.description ilike '%العميل%');
  select count(*) into n_rows from public.migration_log;
  select count(*) into legacy_null from public.migration_log where actor_source is null;

  raise notice 'VERIFY columns=% (3) · legacy_null=%/% · comments=% · current_user=% · proacl=%',
    n_cols, legacy_null, n_rows, n_comments, current_user,
    (select coalesce(array_to_string(proacl,' '),'<default>') from pg_proc where oid='public.migration_log_stamp()'::regprocedure);

  if n_cols <> 3 then raise exception 'VERIFY: أعمدة الفاعل ناقصة'; end if;
  if legacy_null <> n_rows then raise exception 'VERIFY: صف قديم اتعدّل'; end if;
end
$v$;

COMMIT;
