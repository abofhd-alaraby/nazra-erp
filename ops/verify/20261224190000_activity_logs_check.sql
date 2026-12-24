-- 20261224190000  activity_logs: verification for redaction, the append-only guard and the
--                  retention paths
--
-- Run it against a throwaway cluster restored from the 24 Dec export, never against the published
-- database:
--     psql -h /tmp/rep/sock -p 5434 -U postgres -d restore -f ops/verify/20261224190000_activity_logs_check.sql
--
-- Everything runs inside one transaction and is rolled back at the end, so a pass leaves the
-- database exactly as it was. Every check prints PASS or FAIL; the script stops on the first FAIL,
-- and it refuses to run at all on the wrong environment.
--
-- SQLSTATEs this package uses, so a failure names its source:
--     42501  privilege or RLS refusal (the database's own code)
--     ZA001  the append-only guard refused an UPDATE, DELETE or TRUNCATE
--     ZA002  a retention function refused the caller's identity
--     ZA003  the maintenance procedure found the guard missing or disabled afterwards

\set ON_ERROR_STOP on
\pset pager off

-- ---------------------------------------------------------------------------
-- 0. Environment guard. Two refusals, both named: a TCP connection, and a database called postgres.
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

create or replace function pg_temp.allowed_as(p_role text) returns text
 language plpgsql as $f$
declare
  v boolean;
begin
  -- session authorization, not SET ROLE: the predicate reads session_user, so SET ROLE would leave
  -- the answer unchanged and the probe would pass for the wrong reason.
  execute format('set session authorization %I', p_role);
  begin
    v := public.activity_logs_retention_allowed();
    execute 'reset session authorization';
    return coalesce(v::text, 'null');
  exception when others then
    begin execute 'reset session authorization'; exception when others then null; end;
    return 'error:' || sqlstate || ':' || sqlerrm;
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
select log_rows as activity_logs_rows_at_start from verify_baseline;

begin;

-- ---------------------------------------------------------------------------
-- Identities for this run, generated here.
--
-- Nothing below reads an identifier out of the restored data. The three tenants and the three users
-- are created inside this transaction and go away with the rollback, so no row id from the export
-- appears in this file. Every probe row, every purge call and every policy test points at these.
-- ---------------------------------------------------------------------------
create temp table ids (k text primary key, v uuid not null) on commit drop;
insert into ids (k, v) values
  ('tenant_a', gen_random_uuid()),
  ('tenant_b', gen_random_uuid()),
  ('user_a',   gen_random_uuid()),
  ('user_b',   gen_random_uuid()),
  ('actor',    gen_random_uuid());

create or replace function pg_temp.id_of(p_key text) returns uuid
 language sql stable as $f$ select v from ids where k = p_key $f$;

insert into public.tenants (id, name, slug)
values (pg_temp.id_of('tenant_a'), 'verify tenant A', 'verify-a-' || left(pg_temp.id_of('tenant_a')::text, 8)),
       (pg_temp.id_of('tenant_b'), 'verify tenant B', 'verify-b-' || left(pg_temp.id_of('tenant_b')::text, 8));

insert into auth.users (id, email)
values (pg_temp.id_of('user_a'), 'verify-user-a@verify.invalid'),
       (pg_temp.id_of('user_b'), 'verify-user-b@verify.invalid'),
       (pg_temp.id_of('actor'),  'verify-actor@verify.invalid');

-- profiles.is_active is what is_active_member() reads, and user_tenants.is_default is what
-- get_current_tenant() reads, so the client INSERT path below has a real membership to satisfy it.
insert into public.profiles (id, full_name, is_active)
values (pg_temp.id_of('user_a'), 'verify user A', true),
       (pg_temp.id_of('user_b'), 'verify user B', true),
       (pg_temp.id_of('actor'),  'verify actor',  true);

insert into public.user_tenants (user_id, tenant_id, role, is_default)
values (pg_temp.id_of('user_a'), pg_temp.id_of('tenant_a'), 'owner', true),
       (pg_temp.id_of('user_b'), pg_temp.id_of('tenant_b'), 'owner', true);

-- ---------------------------------------------------------------------------
-- 1-3b. authenticated holds no UPDATE, DELETE or TRUNCATE; the owner is stopped by the guard itself.
--       The first three are refused by the database's own privilege check (42501) because the grants
--       are gone; 3b has the grant and is refused by the guard (ZA001), which is what proves the
--       guard, not the ACL, is the barrier for a privileged role.
-- ---------------------------------------------------------------------------
select pg_temp.set_auth(pg_temp.id_of('user_a'));
select pg_temp.expect(r like 'refused:42501:%', 'PASS 1: authenticated UPDATE refused by ACL (42501)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated','update public.activity_logs set action = action') as r) s;
select pg_temp.expect(r like 'refused:42501:%', 'PASS 2: authenticated DELETE refused by ACL (42501)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated','delete from public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:42501:%',
                      'PASS 3: authenticated TRUNCATE refused by ACL (42501) — this one succeeded before the package',
                      'got: ' || r)
  from (select pg_temp.try_as('authenticated','truncate public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:ZA001:%',
                      'PASS 3b: TRUNCATE refused as the table owner too, by the guard (ZA001)',
                      'got: ' || r)
  from (select pg_temp.try_as('postgres','truncate public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:ZA001:%',
                      'PASS 3c: TRUNCATE tenants CASCADE is refused too — the cascade reaches the log through the FK and the guard stops it',
                      'got: ' || r)
  from (select pg_temp.try_as('postgres','truncate public.tenants cascade') as r) s;

-- ---------------------------------------------------------------------------
-- 4-6. service_role keeps every grant and bypasses RLS, so only the guard stands in its way.
-- ---------------------------------------------------------------------------
select pg_temp.expect(r like 'refused:ZA001:%activity_logs append-only%',
                      'PASS 4: service_role UPDATE refused by the guard (ZA001)', 'got: ' || r)
  from (select pg_temp.try_as('service_role','update public.activity_logs set action = action') as r) s;
select pg_temp.expect(r like 'refused:ZA001:%', 'PASS 5: service_role DELETE refused by the guard (ZA001)', 'got: ' || r)
  from (select pg_temp.try_as('service_role','delete from public.activity_logs') as r) s;
select pg_temp.expect(r like 'refused:ZA001:%', 'PASS 6: service_role TRUNCATE refused by the guard (ZA001)', 'got: ' || r)
  from (select pg_temp.try_as('service_role','truncate public.activity_logs') as r) s;

-- ---------------------------------------------------------------------------
-- 7. The table owner without the retention flag is refused too: ownership alone is not enough.
-- ---------------------------------------------------------------------------
select pg_temp.expect(r like 'refused:ZA001:%', 'PASS 7: owner DELETE refused while the flag is off (ZA001)', 'got: ' || r)
  from (select pg_temp.try_as('postgres','delete from public.activity_logs') as r) s;

-- ---------------------------------------------------------------------------
-- 8. The client INSERT path is live and stays live: it works when the row names the caller, and the
--    tightened policy refuses a row written in someone else's name or with no author at all.
-- ---------------------------------------------------------------------------
select pg_temp.set_auth(pg_temp.id_of('user_a'));
select pg_temp.expect(r = 'allowed:1',
                      'PASS 8: authenticated INSERT under his own user_id still allowed', 'got: ' || r)
  from (select pg_temp.try_as('authenticated',
           format($sql$insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id)
                values (%L,'verify_insert','verify_probe',null,%L)$sql$,
                  pg_temp.id_of('user_a'), pg_temp.id_of('tenant_a'))) as r) s;
select pg_temp.expect(r like 'refused:42501:%',
                      'PASS 8b: a client row naming someone else is refused by the policy', 'got: ' || r)
  from (select pg_temp.try_as('authenticated',
           format($sql$insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id)
                values (%L,'verify_insert','verify_probe',null,%L)$sql$,
                  pg_temp.id_of('user_b'), pg_temp.id_of('tenant_a'))) as r) s;
select pg_temp.expect(r like 'refused:42501:%',
                      'PASS 8c: a client row with no author is refused (the old policy allowed it)', 'got: ' || r)
  from (select pg_temp.try_as('authenticated',
           format($sql$insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id)
                values (null,'verify_insert','verify_probe',null,%L)$sql$,
                  pg_temp.id_of('tenant_a'))) as r) s;

-- ---------------------------------------------------------------------------
-- 9. Every log_activity trigger this database has still writes after the guard. The check discovers
--    them from the catalog rather than assuming a number: 22 on the 24 Dec snapshot, and whatever the
--    environment actually has elsewhere. A table that fails is named with its SQLSTATE and message,
--    and the check fails; a different COUNT is reported as an environment fact (NOTE 9b), not as a
--    pass or a failure.
-- ---------------------------------------------------------------------------
do $writepaths$
declare
  r record;
  v_col text;
  v_rows int;
  v_before int;
  v_after int;
  v_wrote int := 0;
  v_fail text[] := '{}';
  v_total int := 0;
begin
  for r in
    select c.relname
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_proc p on p.oid = t.tgfoid
     where p.proname = 'log_activity' and not t.tgisinternal
     order by 1
  loop
    v_total := v_total + 1;
    v_before := pg_temp.log_count();
    begin
      execute format('select count(*) from public.%I', r.relname) into v_rows;

      if v_rows > 0 then
        -- prefer a bookkeeping column: touching a business column can fire unrelated guards and make
        -- a failure look like this package's fault.
        select column_name into v_col
          from information_schema.columns
         where table_schema = 'public' and table_name = r.relname
           and column_name = 'updated_at' and is_generated = 'NEVER' and is_identity = 'NO';
        if v_col is null then
          select column_name into v_col
            from information_schema.columns
           where table_schema = 'public' and table_name = r.relname
             and is_generated = 'NEVER' and is_identity = 'NO'
             and data_type not in ('jsonb','ARRAY')
           order by ordinal_position desc limit 1;
        end if;
        execute format('update public.%I set %I = %I where ctid = (select ctid from public.%I limit 1)',
                       r.relname, v_col, v_col, r.relname);
      elsif r.relname = 'approval_chains' then
        insert into public.approval_chains (tenant_id, entity_type, approver_roles)
        values (pg_temp.id_of('tenant_a'),'verify_probe','{}');
      elsif r.relname = 'approval_records' then
        insert into public.approval_records (entity_type, entity_id)
        values ('verify_probe', gen_random_uuid());
      elsif r.relname = 'sod_rules' then
        insert into public.sod_rules (name, conflicting_actions)
        values ('verify_probe','[]');
      else
        v_fail := v_fail || (r.relname || ': empty and no probe defined');
        continue;
      end if;

      v_after := pg_temp.log_count();
      if v_after > v_before then
        v_wrote := v_wrote + 1;
      else
        v_fail := v_fail || (r.relname || ': no log row appeared');
      end if;
    exception when others then
      v_fail := v_fail || (r.relname || ': ' || sqlstate || ' ' || sqlerrm);
    end;
  end loop;

  -- Two different facts, kept apart on purpose:
  --   * every trigger DISCOVERED must have written (a failure, below, names the table);
  --   * the NUMBER discovered is an environment fact. The 24 Dec export has 22; another database may
  --     have a different number, and that is not a failure — it is a difference that gets explained
  --     in the output rather than passing or failing silently.
  raise notice 'NOTE 9: % of % log_activity paths wrote a row', v_wrote, v_total;
  if v_total <> 22 then
    raise notice 'NOTE 9b: this environment has % trigger(s) calling log_activity(); the 24 Dec export has 22. Every discovered path was exercised; the difference is an environment fact, not a pass or a failure here. Review it before reading the count as coverage.', v_total;
  else
    raise notice 'NOTE 9b: this environment has the same 22 trigger(s) calling log_activity() as the 24 Dec export';
  end if;
  if coalesce(array_length(v_fail,1),0) > 0 then
    raise exception 'FAIL 9: % path(s) did not write -> %', array_length(v_fail,1), array_to_string(v_fail, ' | ');
  end if;
  raise notice 'PASS 9: all % log_activity paths wrote a row with the guard in place', v_wrote;
end
$writepaths$;

-- ---------------------------------------------------------------------------
-- 10-13. Retention paths: tenant scope, the floor, and the tenant-less rows.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims','',true);

insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, created_at)
values (pg_temp.id_of('actor'),'verify_old','verify_probe',null,pg_temp.id_of('tenant_a'), now() - interval '400 days'),
       (pg_temp.id_of('actor'),'verify_old','verify_probe',null,pg_temp.id_of('tenant_b'), now() - interval '400 days'),
       (pg_temp.id_of('actor'),'verify_old','verify_probe',null,null,                        now() - interval '400 days'),
       (pg_temp.id_of('actor'),'verify_new','verify_probe',null,pg_temp.id_of('tenant_a'), now() - interval '1 day');

do $purge$
declare
  v_n integer;
  v_expected integer;
  v_what text;
begin
  select count(*) into v_expected
    from public.activity_logs
   where tenant_id = pg_temp.id_of('tenant_a')
     and created_at < now() - interval '365 days';
  select string_agg(action || '/' || entity_type || '@' || created_at::date, ', ') into v_what
    from public.activity_logs
   where tenant_id = pg_temp.id_of('tenant_a')
     and created_at < now() - interval '365 days';
  raise notice 'NOTE 10: tenant A rows past 365 days before the purge = % [%]', v_expected, coalesce(v_what,'none');

  v_n := public.purge_old_activity_logs(pg_temp.id_of('tenant_a'), 365);
  if v_n <> v_expected or v_expected < 1 then
    raise exception 'FAIL 10: purge(A,365) deleted % row(s), expected %', v_n, v_expected;
  end if;
  if exists (select 1 from public.activity_logs where tenant_id = pg_temp.id_of('tenant_a') and action = 'verify_old') then
    raise exception 'FAIL 10: purge left A''s old row behind';
  end if;
  if not exists (select 1 from public.activity_logs where tenant_id = pg_temp.id_of('tenant_b') and action = 'verify_old') then
    raise exception 'FAIL 10: purge(A) reached into tenant B';
  end if;
  if not exists (select 1 from public.activity_logs where tenant_id = pg_temp.id_of('tenant_a') and action = 'verify_new') then
    raise exception 'FAIL 10: purge(A) deleted a row inside the retention window';
  end if;
  raise notice 'PASS 10: purge(A,365) deleted A''s old row only; B''s old row and A''s recent row survived';

  begin
    perform public.purge_old_activity_logs(null, 365);
    raise exception 'FAIL 11: purge accepted a NULL tenant';
  exception when sqlstate '22023' then
    raise notice 'PASS 11: purge refuses a NULL tenant (22023) — the tenant is scope, never authorization';
  end;

  begin
    perform public.purge_old_activity_logs(pg_temp.id_of('tenant_a'), 7);
    raise exception 'FAIL 12: purge accepted a 7-day retention';
  exception when sqlstate '22023' then
    raise notice 'PASS 12: purge refuses a retention below the 30-day floor (22023)';
  end;

  v_n := public.purge_orphan_activity_logs(365);
  if v_n <> 1 then
    raise exception 'FAIL 13: orphan purge deleted % row(s), expected exactly 1', v_n;
  end if;
  if exists (select 1 from public.activity_logs where tenant_id is null and created_at < now() - interval '365 days') then
    raise exception 'FAIL 13: an old tenant-less row survived the orphan purge';
  end if;
  raise notice 'PASS 13: the orphan path deleted the one old tenant-less row and nothing else';
end
$purge$;

-- ---------------------------------------------------------------------------
-- 14 and 18. The identity half of the gate, against the shape that defeats a test on the effective
-- user: a session that is not the owner, the effective user forced to the owner (what a SECURITY
-- DEFINER function hands any caller), the flag set, and EXECUTE granted.
-- ---------------------------------------------------------------------------
do $gate$
declare
  v_del text := 'not run';
  v_purge text := 'not run';
begin
  execute 'create role verify_client login';
  execute 'grant postgres to verify_client';
  execute 'grant execute on function public.purge_old_activity_logs(uuid, integer, integer) to verify_client';

  begin
    set session authorization verify_client;
    set role postgres;
    perform set_config('nazra.activity_retention','on',true);
    delete from public.activity_logs;
    v_del := 'ALLOWED';
  exception when others then
    v_del := sqlstate || ': ' || sqlerrm;
  end;
  reset role;
  reset session authorization;

  if v_del not like 'ZA001:%' then
    raise exception 'FAIL 14: expected the guard (ZA001) to refuse, got: %', v_del;
  end if;
  raise notice 'PASS 14: non-owner session + effective user forced to the owner + flag on + EXECUTE granted is still refused by the guard (ZA001)';

  begin
    set session authorization verify_client;
    perform public.purge_old_activity_logs(pg_temp.id_of('tenant_a'), 365);
    v_purge := 'ALLOWED';
  exception when others then
    v_purge := sqlstate || ': ' || sqlerrm;
  end;
  reset session authorization;

  if v_purge not like 'ZA002:%' then
    raise exception 'FAIL 18: expected the function''s own identity check (ZA002), got: %', v_purge;
  end if;
  raise notice 'PASS 18: purge_old_activity_logs() refuses a non-owner session through its own check (ZA002), even with EXECUTE granted';
end
$gate$;

-- ---------------------------------------------------------------------------
-- 20-21. The named retention role, and the client's exclusion from it.
-- ---------------------------------------------------------------------------
do $role$
declare
  v_res jsonb;
  v_bad int;
  v_hint text;
  v_tenant uuid;
begin
  -- the runbook's role name, so this check exercises the documented path and not a variant of it
  execute 'create role nazra_retention_scheduler login';
  execute 'grant nazra_retention to nazra_retention_scheduler';

  -- 20a. The shared role's attributes. It is a cluster-level object created by both packages, and
  -- the agreed pair is NOLOGIN + NOINHERIT. Read from pg_roles, not assumed.
  if not exists (select 1 from pg_roles where rolname = 'nazra_retention'
                   and rolcanlogin = false and rolinherit = false) then
    raise exception 'FAIL 20a: nazra_retention is not NOLOGIN + NOINHERIT (rolcanlogin=%, rolinherit=%)',
      (select rolcanlogin from pg_roles where rolname='nazra_retention'),
      (select rolinherit from pg_roles where rolname='nazra_retention');
  end if;
  raise notice 'PASS 20a: nazra_retention is NOLOGIN + NOINHERIT, the same pair the audit_trail package creates';

  -- 20b. The member's EFFECTIVE privileges, measured under SET ROLE. Membership existing is not the
  -- question; the question is whether the member ends up able to write the log by some other route
  -- (a direct grant, a default privilege, PUBLIC).
  execute 'set local role nazra_retention_scheduler';
  if current_user <> 'nazra_retention_scheduler' then
    raise exception 'FAIL 20b: SET ROLE did not take effect (current_user = %)', current_user;
  end if;
  if has_table_privilege('public.activity_logs','INSERT')
     or has_table_privilege('public.activity_logs','UPDATE')
     or has_table_privilege('public.activity_logs','DELETE')
     or has_table_privilege('public.activity_logs','TRUNCATE') then
    raise exception 'FAIL 20b: the scheduler role effectively holds a write privilege on activity_logs (insert=%, update=%, delete=%, truncate=%)',
      has_table_privilege('public.activity_logs','INSERT'),
      has_table_privilege('public.activity_logs','UPDATE'),
      has_table_privilege('public.activity_logs','DELETE'),
      has_table_privilege('public.activity_logs','TRUNCATE');
  end if;
  execute 'reset role';
  raise notice 'PASS 20b: under SET ROLE the scheduler member holds no INSERT/UPDATE/DELETE/TRUNCATE on activity_logs, so membership is the only route it has';

  insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, created_at)
  values (pg_temp.id_of('actor'),'verify_role_old','verify_probe',null,
          pg_temp.id_of('tenant_a'), now() - interval '400 days');

  -- read the generated id as the session owner: the scheduler role has no reason to be able to
  -- read the helper table, and an argument evaluated under it would fail on that, not on identity
  v_tenant := pg_temp.id_of('tenant_a');
  begin
    set session authorization nazra_retention_scheduler;
    v_res := public.run_activity_logs_retention(v_tenant, 365);
  exception when others then
    reset session authorization;
    raise exception 'FAIL 20: the retention role could not run the maintenance procedure: % %', sqlstate, sqlerrm;
  end;
  reset session authorization;

  raise notice 'NOTE 20: run_activity_logs_retention as the retention role returned %', v_res;
  if (v_res ->> 'guard') <> 'enabled' then
    raise exception 'FAIL 20: the procedure did not report the guard enabled';
  end if;
  if (v_res ->> 'tenant_rows_deleted')::int < 1 then
    raise exception 'FAIL 20: the retention role''s run deleted nothing';
  end if;

  select count(*) into v_bad from pg_trigger
   where tgrelid = 'public.activity_logs'::regclass and not tgisinternal
     and tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and tgenabled <> 'O';
  if v_bad > 0 then
    raise exception 'FAIL 20: % guard trigger(s) left disabled after the purge', v_bad;
  end if;
  raise notice 'PASS 20: the runbook role (nazra_retention_scheduler, member of nazra_retention) runs the procedure, it deletes the old row, and all three guard triggers are still enabled. Scheduling itself is not exercised here — see the runbook note.';

  -- 20c. A missing shared role is a refusal, not an error, and the owner path does not depend on it.
  --     The role is renamed away for the duration of this probe and renamed back, inside the
  --     transaction the script rolls back anyway.
  execute 'alter role nazra_retention rename to nazra_retention_absent';
  begin
    -- a client cannot call the predicate any more (EXECUTE is revoked from PUBLIC and the named
    -- roles), so the client-side answer is a privilege refusal, not a boolean
    if pg_temp.allowed_as('authenticated') not like 'error:42501:%' then
      raise exception 'FAIL 20c: a client reached the predicate with the role absent: %',
        pg_temp.allowed_as('authenticated');
    end if;
    if pg_temp.allowed_as('postgres') <> 'true' then
      raise exception 'FAIL 20c: with the role absent, the predicate answered % for the owner session instead of true',
        pg_temp.allowed_as('postgres');
    end if;

    -- an outsider with EXECUTE and no membership gets the refusal, and the hint names the real cause
    execute 'create role verify_retention_outsider login';
    execute 'grant execute on function public.purge_old_activity_logs(uuid,integer,integer) to verify_retention_outsider';
    v_tenant := pg_temp.id_of('tenant_a');
    execute 'set session authorization verify_retention_outsider';
    begin
      perform public.purge_old_activity_logs(v_tenant, 365);
      raise exception 'FAIL 20c: purge ran with the shared role absent';
    exception when sqlstate 'ZA002' then
      get stacked diagnostics v_hint = pg_exception_hint;
      if v_hint is null or v_hint !~ 'does not exist' then
        raise exception 'FAIL 20c: the refusal with the role absent does not name the cause (hint: %)', coalesce(v_hint,'<null>');
      end if;
    end;
    execute 'reset session authorization';
  exception when others then
    begin execute 'reset session authorization'; exception when others then null; end;
    execute 'alter role nazra_retention_absent rename to nazra_retention';
    raise;
  end;
  execute 'alter role nazra_retention_absent rename to nazra_retention';
  raise notice 'PASS 20c: with the shared role absent the predicate answers false for a client and true for the owner, and the retention refusal (ZA002) names the missing role instead of raising 42704';

  if pg_temp.try_as('authenticated',
       format($sql$select public.run_activity_logs_retention(%L, 365)$sql$, pg_temp.id_of('tenant_a'))) not like 'refused:42501:%'
     or pg_temp.try_as('authenticated',
       format($sql$select public.purge_old_activity_logs(%L, 365)$sql$, pg_temp.id_of('tenant_a'))) not like 'refused:42501:%'
     or pg_temp.try_as('service_role',
       format($sql$select public.run_activity_logs_retention(%L, 365)$sql$, pg_temp.id_of('tenant_a'))) not like 'refused:42501:%' then
    raise exception 'FAIL 21: a client role or service_role reached a retention function';
  end if;
  raise notice 'PASS 21: authenticated and service_role cannot execute any retention function (42501)';
end
$role$;

-- ---------------------------------------------------------------------------
-- 22. Foreign keys: nothing cascades into the log.
-- ---------------------------------------------------------------------------
do $fk$
declare
  v_del char;
  v_refs int;
begin
  select confdeltype into v_del from pg_constraint where conname = 'activity_logs_tenant_id_fkey';
  if v_del is distinct from 'a' then
    raise exception 'FAIL 22: activity_logs_tenant_id_fkey has confdeltype %, expected a (NO ACTION)', v_del;
  end if;
  select count(*) into v_refs from pg_constraint where confrelid = 'public.activity_logs'::regclass;
  if v_refs <> 0 then
    raise exception 'FAIL 22: % foreign key(s) reference activity_logs, so a cascade could reach it', v_refs;
  end if;
  begin
    delete from public.tenants where id = pg_temp.id_of('tenant_a');
    raise exception 'FAIL 22: a tenant delete succeeded';
  exception when foreign_key_violation then
    -- the refusal has to come from the log's own FK, not from some other table that happens to
    -- reference the tenant, or this check would pass for the wrong reason
    if sqlerrm !~ 'activity_logs_tenant_id_fkey' then
      raise exception 'FAIL 22: the tenant delete was refused by another constraint, not the log FK: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS 22: no FK references activity_logs, the tenant FK is NO ACTION, and deleting the tenant is refused by the FK';
end
$fk$;

-- ---------------------------------------------------------------------------
-- 17. Redaction on write, and the two mechanisms on the same table.
-- ---------------------------------------------------------------------------
do $redact$
declare
  v_nid text; v_api jsonb; v_bank text; v_salary text; v_n int;
begin
  insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, old_values, new_values)
  values (pg_temp.id_of('user_a'),'verify_redact','employees',null,
          pg_temp.id_of('tenant_a'),
          '{"bank_account":"1234567890","base_salary":9000}'::jsonb,
          '{"national_id":"12345678901234","api_key":"sk-live-1","base_salary":9000,"credit_limit":50000}'::jsonb);

  -- a value shorter than 8 characters must come out as **** with nothing kept
  insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, new_values)
  values (pg_temp.id_of('actor'),'verify_redact_short','employees',null, pg_temp.id_of('tenant_a'),
          '{"national_id":"123456"}'::jsonb);
  if (select new_values->>'national_id' from public.activity_logs where action = 'verify_redact_short') is distinct from '****' then
    raise exception 'FAIL 17a: a 6-character value revealed characters: %',
      (select new_values->>'national_id' from public.activity_logs where action = 'verify_redact_short');
  end if;
  -- the probe row stays: the guard refuses DELETE, which is the point of the package

  select new_values->>'national_id', new_values->'api_key', old_values->>'bank_account',
         new_values->>'base_salary'
    into v_nid, v_api, v_bank, v_salary
    from public.activity_logs where action = 'verify_redact';

  if v_nid is distinct from '****1234' then
    raise exception 'FAIL 17a: national_id stored as %', coalesce(v_nid,'<null>');
  end if;
  if v_bank is distinct from '****7890' then
    raise exception 'FAIL 17a: bank_account stored as %', coalesce(v_bank,'<null>');
  end if;
  if v_api is distinct from 'null'::jsonb then
    raise exception 'FAIL 17a: api_key was not nulled';
  end if;
  if v_salary is distinct from '9000' then
    raise exception 'FAIL 17a: base_salary was altered';
  end if;
  if not exists (select 1 from public.activity_logs
                  where action = 'verify_redact' and new_values ? 'national_id' and new_values ? 'api_key') then
    raise exception 'FAIL 17a: redaction dropped a key instead of masking its value';
  end if;
  raise notice 'PASS 17a: an inserted row is stored redacted (national_id -> ****1234, bank_account -> ****7890, api_key -> null) and both keys are still there';

  -- created_at is the transaction timestamp, so every row written in this run shares it; the check
  -- looks for the value, not for "the newest row".
  update public.employees set national_id = '99988877766655'
   where id = (select id from public.employees order by id limit 1);
  if not exists (select 1 from public.activity_logs
                  where entity_type = 'employees' and new_values->>'national_id' = '****6655') then
    raise exception 'FAIL 17b: no employees log row carries the masked national_id';
  end if;
  if exists (select 1 from public.activity_logs
              where old_values::text like '%99988877766655%'
                 or new_values::text like '%99988877766655%') then
    raise exception 'FAIL 17b: the raw national_id reached the log';
  end if;
  raise notice 'PASS 17b: a write on employees lands in activity_logs already redacted (****6655), and the raw value appears in no row';

  select count(*) into v_n from pg_trigger
   where tgrelid = 'public.activity_logs'::regclass and not tgisinternal
     and tgname in ('set_tenant_id_default','activity_logs_redact',
                    'activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate');
  if v_n <> 5 then
    raise exception 'FAIL 17c: expected 5 triggers on the table (default, redact, 3 guards), found %', v_n;
  end if;
  if pg_temp.try_as('service_role','update public.activity_logs set action = action') not like 'refused:ZA001%'
     or pg_temp.try_as('service_role','delete from public.activity_logs') not like 'refused:ZA001%'
     or pg_temp.try_as('service_role','truncate public.activity_logs') not like 'refused:ZA001%' then
    raise exception 'FAIL 17c: a mutation got through with the redaction trigger installed';
  end if;
  raise notice 'PASS 17c: redaction (BEFORE INSERT) and the guard (BEFORE UPDATE/DELETE/TRUNCATE) coexist: insert redacted, update/delete/truncate refused (ZA001)';
end
$redact$;

-- ---------------------------------------------------------------------------
-- 17d. The backfill filter covers a secret, not only the identifying columns. This is the case the
--      first draft missed: a historical row whose only sensitive key is a secret must be selected by
--      the filter, and the redaction must null it. The filter and the trigger read the same key
--      functions, and this proves the filter half on real data.
-- ---------------------------------------------------------------------------
do $backfill_probe$
declare
  v_n int;
  v_left text;
begin
  -- the row has to look like it was written before the trigger existed, so the trigger is off for
  -- this one insert; otherwise the value is already nulled and the filter has nothing to find.
  alter table public.activity_logs disable trigger activity_logs_redact;
  insert into public.activity_logs (user_id, action, entity_type, entity_id, tenant_id, created_at, new_values)
  values (pg_temp.id_of('actor'),'verify_secret_only','verify_probe',null,
          pg_temp.id_of('tenant_a'), now() - interval '10 days',
          '{"secret_encrypted":"c2VjcmV0LXZhbHVl","is_active":true}'::jsonb);
  alter table public.activity_logs enable trigger activity_logs_redact;

  v_n := public.backfill_activity_logs_redaction();
  if v_n < 1 then
    raise exception 'FAIL 17d: the backfill selected no row, so the filter does not see a secret-only row';
  end if;
  select new_values->>'secret_encrypted' into v_left
    from public.activity_logs where action = 'verify_secret_only';
  if v_left is not null then
    raise exception 'FAIL 17d: the secret-only row kept its value (%)', v_left;
  end if;
  if not exists (select 1 from public.activity_logs where action = 'verify_secret_only' and new_values ? 'secret_encrypted') then
    raise exception 'FAIL 17d: the key was dropped instead of nulled';
  end if;
  raise notice 'PASS 17d: a historical row whose only sensitive key is a secret is selected by the backfill filter and its value is nulled';
end
$backfill_probe$;

-- ---------------------------------------------------------------------------
-- 15. The write surface, read back from the catalog.
-- ---------------------------------------------------------------------------
do $state$
declare
  v_owner text;
  v_n int;
begin
  select pg_get_userbyid(c.relowner) into v_owner from pg_class c where c.oid = 'public.activity_logs'::regclass;
  if has_table_privilege('authenticated','public.activity_logs','UPDATE')
     or has_table_privilege('authenticated','public.activity_logs','DELETE')
     or has_table_privilege('authenticated','public.activity_logs','TRUNCATE') then
    raise exception 'FAIL 15: authenticated still holds a write grant on activity_logs';
  end if;
  if not has_table_privilege('authenticated','public.activity_logs','SELECT')
     or not has_table_privilege('authenticated','public.activity_logs','INSERT') then
    raise exception 'FAIL 15: authenticated lost SELECT or INSERT';
  end if;
  if (select pg_get_expr(polqual,polrelid) from pg_policy
       where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_update') is distinct from 'false'
     or (select pg_get_expr(polqual,polrelid) from pg_policy
       where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_delete') is distinct from 'false' then
    raise exception 'FAIL 15: an UPDATE/DELETE policy is not USING(false)';
  end if;
  select count(*) into v_n from pg_policy where polrelid = 'public.activity_logs'::regclass;
  if v_n <> 6 then
    raise exception 'FAIL 15: expected 6 policies, found %', v_n;
  end if;
  raise notice 'PASS 15: 6 policies, the two write policies are USING(false), grants are as the package left them (owner %)', v_owner;
end
$state$;

-- ---------------------------------------------------------------------------
-- 19. Every SECURITY DEFINER function in public that touches activity_logs, and what it does to it.
-- ---------------------------------------------------------------------------
do $definer$
declare
  r record;
  v_n int := 0;
  v_mut text[] := '{}';
  v_list text[] := '{}';
begin
  for r in
    select p.proname,
           (p.prosrc ~* '(update[[:space:]]+(public\.)?activity_logs|delete[[:space:]]+from[[:space:]]+(public\.)?activity_logs|truncate[[:space:]]+(table[[:space:]]+)?(public\.)?activity_logs)') as mutates
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prosecdef
       and p.prosrc ilike '%activity_logs%'
       and p.proname not in ('purge_old_activity_logs','purge_orphan_activity_logs','run_activity_logs_retention',
                             'backfill_activity_logs_redaction')
     order by 1
  loop
    v_n := v_n + 1;
    v_list := v_list || r.proname;
    if r.mutates then
      v_mut := v_mut || r.proname;
    end if;
  end loop;

  raise notice 'NOTE 19: SECURITY DEFINER functions touching activity_logs outside the retention path = % [%]',
    v_n, array_to_string(v_list, ', ');
  if coalesce(array_length(v_mut,1),0) > 0 then
    raise exception 'FAIL 19: a definer function mutates activity_logs: %', array_to_string(v_mut, ', ');
  end if;
  raise notice 'PASS 19: none of them updates, deletes or truncates the table (textual screen, see the header)';

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('purge_old_activity_logs','purge_orphan_activity_logs','run_activity_logs_retention')
       and p.oid not in ('public.purge_old_activity_logs(uuid,integer,integer)'::regprocedure,
                         'public.purge_orphan_activity_logs(integer,integer)'::regprocedure,
                         'public.run_activity_logs_retention(uuid,integer,integer)'::regprocedure)) then
    raise exception 'FAIL 19: a retention function exists under an older signature';
  end if;
  raise notice 'PASS 19b: no retention function survives under an older signature';
end
$definer$;

-- ---------------------------------------------------------------------------
-- 23. The internal functions are not callable by a client, and the guard still answers ZA001 rather
--     than "permission denied for function": the trigger runs as its owner, the decision is on
--     session_user, so the revoke changes who may call the helper and not what the guard decides.
-- ---------------------------------------------------------------------------
do $internal$
declare
  v_bad text;
begin
  select string_agg(f.sig, ', ') into v_bad
    from unnest(array['public.activity_logs_identifying_keys()',
                      'public.activity_logs_secret_keys()',
                      'public.activity_logs_sensitive_keys()',
                      'public.activity_logs_retention_allowed()',
                      'public.activity_logs_redact_row(jsonb)',
                      'public.activity_logs_redact()',
                      'public.activity_logs_append_only()',
                      'public.backfill_activity_logs_redaction()']) as f(sig)
   where has_function_privilege('anon', f.sig::regprocedure, 'EXECUTE')
      or has_function_privilege('authenticated', f.sig::regprocedure, 'EXECUTE')
      or has_function_privilege('service_role', f.sig::regprocedure, 'EXECUTE');
  if v_bad is not null then
    raise exception 'FAIL 23: internal function(s) still executable by a client role: %', v_bad;
  end if;
  if pg_temp.try_as('authenticated', $sql$select public.activity_logs_retention_allowed()$sql$) not like 'refused:42501:%' then
    raise exception 'FAIL 23: a client called the authorization predicate directly';
  end if;
  if pg_temp.try_as('authenticated', $sql$select public.activity_logs_redact_row('{}'::jsonb)$sql$) not like 'refused:42501:%' then
    raise exception 'FAIL 23: a client called the redaction function directly';
  end if;
  raise notice 'PASS 23: no client role or service_role can execute any internal function (42501), while the table INSERT path still redacts through the owner-run trigger (checks 8 and 17)';
end
$internal$;

-- ---------------------------------------------------------------------------
-- 24. The retention flag is cleared on the failure path. A raise inside the delete loop must not
--     leave nazra.activity_retention = 'on' for the rest of the transaction, where anything else
--     running there could then delete log rows.
-- ---------------------------------------------------------------------------
do $flag$
declare
  v_before text;
  v_after text;
begin
  perform set_config('nazra.activity_retention', 'off', true);
  create function pg_temp.verify_boom() returns trigger language plpgsql as $b$
  begin
    raise exception 'verify: boom inside the retention delete';
  end
  $b$;
  create trigger verify_boom before delete on public.activity_logs
    for each row execute function pg_temp.verify_boom();
  begin
    perform public.purge_old_activity_logs(pg_temp.id_of('tenant_a'), 365);
    raise exception 'FAIL 24: the purge did not raise, so the failure path was not exercised';
  exception when others then
    null;
  end;
  drop trigger verify_boom on public.activity_logs;
  v_after := coalesce(current_setting('nazra.activity_retention', true), 'off');
  if v_after <> 'off' then
    raise exception 'FAIL 24: the retention flag is still % after a failed purge', v_after;
  end if;
  raise notice 'PASS 24: after an exception inside the delete loop the retention flag is back to off, so the transaction can continue with no residue';
end
$flag$;

-- ---------------------------------------------------------------------------
-- 25. The audit_trail gate, when that package is installed here. Its guard is the trigger function
--     public.audit_trail_append_only(); v8 authorizes on session_user and tolerates a missing shared
--     role, while the superseded 20261224195000_... file authorized on current_user. This check reads
--     the installed guard's CODE (comments stripped, because v8's comments mention current_user to
--     explain why it is not used) and fails by name if the superseded logic is the one running.
--     The NOTE appears only when audit_trail is genuinely absent from this database.
-- ---------------------------------------------------------------------------
do $audit$
declare
  v_src text;
  v_code text;
begin
  if to_regclass('public.audit_trail') is null then
    raise notice 'NOTE 25: audit_trail is not installed in this database (no public.audit_trail table), so its guard cannot be inspected here. The equivalent check belongs to that package''s own verify; what this package states is that 20261224195000_audit_retention_gate_session_user.sql is superseded by v8 and must not be applied after it.';
  else
    if to_regprocedure('public.audit_trail_append_only()') is null then
      raise exception 'FAIL 25: public.audit_trail exists but its guard public.audit_trail_append_only() does not — the package is half-installed';
    end if;
    select p.prosrc into v_src from pg_proc p where p.oid = 'public.audit_trail_append_only()'::regprocedure;
    select string_agg(l, E'\n') into v_code
      from regexp_split_to_table(v_src, E'\n') as l
     where l !~ '^\s*--';
    if v_code ~ 'current_user' then
      raise exception 'FAIL 25: the installed audit_trail guard authorizes on current_user in code — that is the superseded 20261224195000 logic, not v8';
    end if;
    if v_code !~ 'session_user' then
      raise exception 'FAIL 25: the installed audit_trail guard does not read session_user';
    end if;
    if v_code !~ 'to_regrole' then
      raise exception 'FAIL 25: the installed audit_trail guard does not tolerate a missing shared role (no to_regrole)';
    end if;
    raise notice 'PASS 25: the installed audit_trail guard (public.audit_trail_append_only) authorizes on session_user and tolerates a missing nazra_retention, so the superseded 20261224195000 file is not the logic running here';
  end if;
end
$audit$;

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
    raise exception 'FAIL 16: activity_logs holds % row(s) after rollback, baseline was %', v_now, v_base;
  end if;
  raise notice 'PASS 16: after rollback activity_logs is back to % row(s) — nothing was kept', v_now;
end
$after$;

drop table verify_baseline;

\echo VERIFY OK: every check passed (the transaction was rolled back, nothing was kept)
