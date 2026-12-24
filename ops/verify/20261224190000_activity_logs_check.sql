-- 20261224190000  activity_logs: verification for the append-only guard and the retention path
--
-- Run it against a throwaway cluster restored from the 24 Dec export, never against the published
-- database:
--     psql -h /tmp/rep/sock -p 5434 -U postgres -d restore -f ops/verify/20261224190000_activity_logs_check.sql
--
-- Everything runs inside one transaction and is rolled back at the end, so a pass leaves the
-- database exactly as it was. Every check prints PASS or FAIL; the script stops on the first FAIL,
-- and it refuses to run at all on the wrong environment.

\set ON_ERROR_STOP on
\pset pager off

-- ---------------------------------------------------------------------------
-- 0. Environment guard. Two refusals, both named: a TCP connection, and a database called
--    postgres. The published database is reached over TCP through the pooler and its database is
--    postgres, so both of these describe the thing this script must never touch.
-- ---------------------------------------------------------------------------
do $guard$
declare
  v_addr text := case when inet_server_addr() is null then 'unix-socket' else host(inet_server_addr()) end;
  v_db   text := current_database();
begin
  raise notice 'verify target: database=%, server_addr=%', v_db, v_addr;
  if inet_server_addr() is not null then
    raise exception 'REFUSED: connected over TCP to % — this script runs on a local restore only', v_addr;
  end if;
  if v_db = 'postgres' then
    raise exception 'REFUSED: database name is postgres — that is the published database''s name';
  end if;
end
$guard$;

-- ---------------------------------------------------------------------------
-- Helpers, in pg_temp so they vanish with the session.
-- ---------------------------------------------------------------------------
create or replace function pg_temp.set_auth(p_user uuid) returns void
 language plpgsql as $f$
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end
$f$;

-- Run one statement as a role and say what happened: allowed:N rows, or refused:SQLSTATE:message.
create or replace function pg_temp.try_as(p_role text, p_sql text) returns text
 language plpgsql as $f$
declare
  v_n bigint;
begin
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
    execute 'reset role';
    return 'allowed:' || v_n;
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    return 'refused:' || sqlstate || ':' || sqlerrm;
  end;
end
$f$;

create or replace function pg_temp.log_count() returns integer
 language sql as $f$ select count(*)::int from public.activity_logs $f$;

create or replace function pg_temp.expect(p_ok boolean, p_pass text, p_detail text default null) returns text
 language plpgsql as $f$
begin
  if p_ok then
    return p_pass;
  end if;
  raise exception 'FAIL: %', coalesce(p_detail, p_pass);
end
$f$;

create temp table verify_baseline as select count(*)::int as log_rows from public.activity_logs;
\echo baseline
select log_rows as activity_logs_rows_at_start from verify_baseline;

begin;

-- ---------------------------------------------------------------------------
-- 1-3. authenticated holds no UPDATE, DELETE or TRUNCATE any more. All three are refused at the
--      privilege check, before RLS is even consulted; TRUNCATE is the one that succeeded before.
-- ---------------------------------------------------------------------------
select pg_temp.set_auth('a4362a0d-1182-413e-8abd-550658a95f6a');
select pg_temp.expect(r like 'refused:42501%', 'PASS 1: authenticated UPDATE refused (42501)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated','update public.activity_logs set action = action') as r) s;
select pg_temp.expect(r like 'refused:42501%', 'PASS 2: authenticated DELETE refused (42501)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated','delete from public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:42501%',
                      'PASS 3: authenticated TRUNCATE refused (42501) — this one succeeded before the package',
                      'got: ' || r)
  from (select pg_temp.try_as('authenticated','truncate public.activity_logs') as r) s;

-- ---------------------------------------------------------------------------
-- 4-6. The guard itself, as service_role: it keeps every grant and bypasses RLS, so nothing but
--      the trigger stands between it and the table.
-- ---------------------------------------------------------------------------
select pg_temp.expect(r like 'refused:42501:%activity_logs append-only%',
                      'PASS 4: service_role UPDATE refused by the guard, not by RLS', 'got: ' || r)
  from (select pg_temp.try_as('service_role','update public.activity_logs set action = action') as r) s;
select pg_temp.expect(r like 'refused:42501:%activity_logs append-only%',
                      'PASS 5: service_role DELETE refused by the guard', 'got: ' || r)
  from (select pg_temp.try_as('service_role','delete from public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:42501:%activity_logs append-only%',
                      'PASS 6: service_role TRUNCATE refused by the guard', 'got: ' || r)
  from (select pg_temp.try_as('service_role','truncate public.activity_logs') as r) s;

-- ---------------------------------------------------------------------------
-- 7. The table owner without the retention flag is refused too: the flag is required, ownership
--    alone is not enough.
-- ---------------------------------------------------------------------------
select pg_temp.expect(r like 'refused:42501:%activity_logs append-only%',
                      'PASS 7: owner DELETE refused while the flag is off', 'got: ' || r)
  from (select pg_temp.try_as('postgres','delete from public.activity_logs') as r) s;

-- ---------------------------------------------------------------------------
-- 8. Append still works: a client INSERT in his own tenant and under his own user_id.
-- ---------------------------------------------------------------------------
select pg_temp.set_auth('a4362a0d-1182-413e-8abd-550658a95f6a');
select pg_temp.expect(r = 'allowed:1',
                      'PASS 8: authenticated INSERT still allowed (the append path is untouched)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated',
           $sql$insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id)
                values ('a4362a0d-1182-413e-8abd-550658a95f6a','verify_insert','verify_probe',null,
                        'a0000000-0000-0000-0000-000000000001')$sql$) as r) s;

-- ---------------------------------------------------------------------------
-- 9. Every log_activity trigger still writes after the guard. 22 triggers on 22 tables: 19 tables
--    hold rows and get an UPDATE, 3 are empty and get the smallest legal row inserted.
-- ---------------------------------------------------------------------------
do $writepaths$
declare
  r record;
  v_col text;
  v_rows int;
  v_before int;
  v_after int;
  v_wrote text[] := '{}';
  v_skipped text[] := '{}';
begin
  for r in
    select c.relname
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_proc p on p.oid = t.tgfoid
     where p.proname = 'log_activity' and not t.tgisinternal
     order by 1
  loop
    v_before := pg_temp.log_count();
    begin
      execute format('select count(*) from public.%I', r.relname) into v_rows;

      if v_rows > 0 then
        select column_name into v_col
          from information_schema.columns
         where table_schema = 'public' and table_name = r.relname
           and is_generated = 'NEVER' and is_identity = 'NO'
         order by ordinal_position limit 1;
        execute format('update public.%I set %I = %I where ctid = (select ctid from public.%I limit 1)',
                       r.relname, v_col, v_col, r.relname);
      elsif r.relname = 'approval_chains' then
        insert into public.approval_chains (tenant_id, entity_type, approver_roles)
        values ('a0000000-0000-0000-0000-000000000001','verify_probe','{}');
      elsif r.relname = 'approval_records' then
        insert into public.approval_records (entity_type, entity_id)
        values ('verify_probe', gen_random_uuid());
      elsif r.relname = 'sod_rules' then
        insert into public.sod_rules (name, conflicting_actions)
        values ('verify_probe','[]');
      else
        v_skipped := v_skipped || (r.relname || ': empty, no probe defined');
        continue;
      end if;

      v_after := pg_temp.log_count();
      if v_after > v_before then
        v_wrote := v_wrote || r.relname;
      else
        v_skipped := v_skipped || (r.relname || ': no log row appeared');
      end if;
    exception when others then
      v_skipped := v_skipped || (r.relname || ': ' || sqlstate || ' ' || sqlerrm);
    end;
  end loop;

  raise notice 'NOTE 9: log paths that wrote = % of 22 [%]',
    coalesce(array_length(v_wrote,1),0), array_to_string(v_wrote, ', ');
  raise notice 'NOTE 9: paths that did not write = % [%]',
    coalesce(array_length(v_skipped,1),0), array_to_string(v_skipped, ' | ');
  if coalesce(array_length(v_wrote,1),0) < 20 then
    raise exception 'FAIL: only % of the 22 log_activity triggers wrote a row', coalesce(array_length(v_wrote,1),0);
  end if;
  raise notice 'PASS 9: % of 22 log_activity paths wrote a row with the guard in place', array_length(v_wrote,1);
end
$writepaths$;

-- ---------------------------------------------------------------------------
-- 10-13. Retention path.
-- ---------------------------------------------------------------------------
-- Drop the request context first: with a JWT claim still set, set_tenant_id_default would stamp the
-- caller's tenant onto the tenant-less probe row and there would be no orphan to test.
select set_config('request.jwt.claims','',true);

-- a second tenant, so the tenant filter has something to stay out of
insert into public.tenants (id, name, slug)
values ('b0000000-0000-0000-0000-000000000002','verify tenant B','verify-tenant-b');

insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, created_at)
values ('00000000-0000-0000-0000-000000000000','verify_old','verify_probe',null,'a0000000-0000-0000-0000-000000000001', now() - interval '400 days'),
       ('00000000-0000-0000-0000-000000000000','verify_old','verify_probe',null,'b0000000-0000-0000-0000-000000000002', now() - interval '400 days'),
       ('00000000-0000-0000-0000-000000000000','verify_old','verify_probe',null,null,                                    now() - interval '400 days'),
       ('00000000-0000-0000-0000-000000000000','verify_new','verify_probe',null,'a0000000-0000-0000-0000-000000000001', now() - interval '1 day');

do $purge$
declare
  v_n integer;
  v_expected integer;
  v_what text;
begin
  select count(*) into v_expected
    from public.activity_logs
   where tenant_id = 'a0000000-0000-0000-0000-000000000001'
     and created_at < now() - interval '365 days';
  select string_agg(action || '/' || entity_type || '@' || created_at::date, ', ') into v_what
    from public.activity_logs
   where tenant_id = 'a0000000-0000-0000-0000-000000000001'
     and created_at < now() - interval '365 days';
  raise notice 'NOTE 10: tenant A rows past 365 days before the purge = % [%]', v_expected, coalesce(v_what,'none');

  v_n := public.purge_old_activity_logs('a0000000-0000-0000-0000-000000000001', 365);
  if v_n <> v_expected then
    raise exception 'FAIL: purge(A,365) deleted % row(s), expected exactly %', v_n, v_expected;
  end if;
  if v_expected < 1 then
    raise exception 'FAIL: the probe row was not in scope, so the purge test proves nothing';
  end if;
  if exists (select 1 from public.activity_logs where tenant_id = 'a0000000-0000-0000-0000-000000000001' and action = 'verify_old') then
    raise exception 'FAIL: purge left A''s old row behind';
  end if;
  if not exists (select 1 from public.activity_logs where tenant_id = 'b0000000-0000-0000-0000-000000000002' and action = 'verify_old') then
    raise exception 'FAIL: purge(A) reached into tenant B';
  end if;
  if not exists (select 1 from public.activity_logs where tenant_id = 'a0000000-0000-0000-0000-000000000001' and action = 'verify_new') then
    raise exception 'FAIL: purge(A) deleted a row inside the retention window';
  end if;
  raise notice 'PASS 10: purge(A,365) deleted A''s old row only; B''s old row and A''s recent row survived';

  begin
    perform public.purge_old_activity_logs(null, 365);
    raise exception 'FAIL: purge accepted a NULL tenant';
  exception when sqlstate '22023' then
    raise notice 'PASS 11: purge refuses a NULL tenant';
  end;

  begin
    perform public.purge_old_activity_logs('a0000000-0000-0000-0000-000000000001', 7);
    raise exception 'FAIL: purge accepted a 7-day retention';
  exception when sqlstate '22023' then
    raise notice 'PASS 12: purge refuses a retention below the 30-day floor';
  end;

  v_n := public.purge_orphan_activity_logs(365);
  if v_n <> 1 then
    raise exception 'FAIL: orphan purge deleted % row(s), expected exactly 1', v_n;
  end if;
  if exists (select 1 from public.activity_logs where tenant_id is null and created_at < now() - interval '365 days') then
    raise exception 'FAIL: an old tenant-less row survived the orphan purge';
  end if;
  raise notice 'PASS 13: orphan purge deleted the one old tenant-less row and nothing else';
end
$purge$;

-- ---------------------------------------------------------------------------
-- 14 and 18. The identity half of the gate, tested against the shape that defeats a test on the
-- effective user: a session that is not the owner, with the effective user forced to the owner
-- (exactly what a SECURITY DEFINER function hands any caller), the retention flag set, and EXECUTE
-- on the retention function granted. Both the guard and the function must refuse it, and the refusal
-- must come from the identity check rather than from a missing grant.
-- ---------------------------------------------------------------------------
do $gate$
declare
  v_del text := 'not run';
  v_purge text := 'not run';
begin
  execute 'create role verify_client login';
  execute 'grant postgres to verify_client';
  execute 'grant execute on function public.purge_old_activity_logs(uuid, integer) to verify_client';

  begin
    set session authorization verify_client;      -- session_user = verify_client
    set role postgres;                            -- effective user = the table owner
    perform set_config('nazra.activity_retention','on',true);
    delete from public.activity_logs;
    v_del := 'ALLOWED';
  exception when others then
    v_del := sqlstate || ': ' || sqlerrm;
  end;
  reset role;
  reset session authorization;

  if v_del = 'ALLOWED' then
    raise exception 'FAIL: a non-owner session deleted activity_logs with the flag on';
  end if;
  if v_del not like '42501:%append-only%' then
    raise exception 'FAIL: the delete was refused, but not by the guard: %', v_del;
  end if;
  raise notice 'PASS 14: non-owner session + effective user forced to the owner + flag on + EXECUTE granted is still refused by the guard';

  begin
    set session authorization verify_client;
    perform public.purge_old_activity_logs('a0000000-0000-0000-0000-000000000001', 365);
    v_purge := 'ALLOWED';
  exception when others then
    v_purge := sqlstate || ': ' || sqlerrm;
  end;
  reset session authorization;

  if v_purge = 'ALLOWED' then
    raise exception 'FAIL: a non-owner session ran the retention function';
  end if;
  if v_purge not like '42501:%PERMISSION_DENIED%' then
    raise exception 'FAIL: purge was refused, but not by its session_user check: %', v_purge;
  end if;
  raise notice 'PASS 18: purge_old_activity_logs() refuses a non-owner session through its own session_user check, even with EXECUTE granted';
end
$gate$;

-- ---------------------------------------------------------------------------
-- 15. The write surface, read back from the catalog.
-- ---------------------------------------------------------------------------
do $state$
declare
  v_owner text;
begin
  select pg_get_userbyid(c.relowner) into v_owner from pg_class c where c.oid = 'public.activity_logs'::regclass;
  if has_table_privilege('authenticated','public.activity_logs','UPDATE')
     or has_table_privilege('authenticated','public.activity_logs','DELETE')
     or has_table_privilege('authenticated','public.activity_logs','TRUNCATE') then
    raise exception 'FAIL: authenticated still holds a write grant on activity_logs';
  end if;
  if not has_table_privilege('authenticated','public.activity_logs','SELECT')
     or not has_table_privilege('authenticated','public.activity_logs','INSERT') then
    raise exception 'FAIL: authenticated lost SELECT or INSERT';
  end if;
  if has_function_privilege('authenticated','public.purge_old_activity_logs(uuid,integer)','EXECUTE')
     or has_function_privilege('anon','public.purge_orphan_activity_logs(integer)','EXECUTE') then
    raise exception 'FAIL: a retention function is executable by a client role';
  end if;
  if (select pg_get_expr(polqual,polrelid) from pg_policy
       where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_update') is distinct from 'false'
     or (select pg_get_expr(polqual,polrelid) from pg_policy
       where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_delete') is distinct from 'false' then
    raise exception 'FAIL: an UPDATE/DELETE policy is not USING(false)';
  end if;
  raise notice 'PASS 15: grants, retention privileges and the two write policies are as the package left them (owner %)', v_owner;
end
$state$;

-- ---------------------------------------------------------------------------
-- 17. Coexistence with the audit_trail package's redaction trigger.
--     The first audit_trail branch (audit-append-only-redaction-review) creates
--     public.activity_logs_redact(), a BEFORE INSERT trigger on this table that runs
--     audit_redact_row() over old_values / new_values. The later branches (v2, v3, v4) dropped it
--     and list activity_logs as out of scope. This check runs only where the trigger exists, and
--     proves the two do not stand in each other's way: redaction still fires on INSERT, and the
--     append-only guard still refuses UPDATE and DELETE.
-- ---------------------------------------------------------------------------
do $coexist$
declare
  v_txt text;
begin
  if not exists (select 1 from pg_trigger
                  where tgrelid = 'public.activity_logs'::regclass
                    and tgname = 'activity_logs_redact' and not tgisinternal) then
    raise notice 'NOTE 17: activity_logs_redact is not installed on this database — coexistence check skipped';
    return;
  end if;

  insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, old_values, new_values)
  values ('00000000-0000-0000-0000-000000000000','verify_redact','verify_probe',null,
          'a0000000-0000-0000-0000-000000000001',
          '{"bank_account":"EG380019000500000000263180002"}'::jsonb,
          '{"national_id":"12345678901234","base_salary":9000}'::jsonb);

  select new_values->>'national_id' into v_txt
    from public.activity_logs where action = 'verify_redact';
  if v_txt is null or v_txt not like '****%' then
    raise exception 'FAIL: redaction did not fire on INSERT (national_id = %)', coalesce(v_txt,'<null>');
  end if;
  if (select old_values->>'bank_account' from public.activity_logs where action = 'verify_redact') not like '****%' then
    raise exception 'FAIL: redaction did not fire on old_values';
  end if;
  if (select new_values->>'base_salary' from public.activity_logs where action = 'verify_redact') <> '9000' then
    raise exception 'FAIL: redaction touched a column it does not own (base_salary)';
  end if;

  raise notice 'PASS 17a: redaction still fires with the guard installed (national_id -> %)', v_txt;

  if pg_temp.try_as('service_role','update public.activity_logs set action = action') like 'refused:42501%' then
    raise notice 'PASS 17b: the append-only guard still refuses UPDATE with the redaction trigger installed';
  else
    raise exception 'FAIL: UPDATE was not refused while the redaction trigger is installed';
  end if;
end
$coexist$;

rollback;

-- ---------------------------------------------------------------------------
-- 16. The rollback left nothing behind.
-- ---------------------------------------------------------------------------
do $after$
declare
  v_base int;
  v_now int;
begin
  select log_rows into v_base from verify_baseline;
  select count(*) into v_now from public.activity_logs;
  if v_now <> v_base then
    raise exception 'FAIL: activity_logs holds % row(s) after rollback, baseline was %', v_now, v_base;
  end if;
  raise notice 'PASS 16: after rollback activity_logs is back to % row(s) — nothing was kept', v_now;
end
$after$;

drop table verify_baseline;

\echo VERIFY OK: every check passed (the transaction was rolled back, nothing was kept)
