-- Verification for 20261224180000_audit_trail_append_only_and_redaction.sql
--
-- Runs by call and changes nothing: every check happens inside one transaction that is rolled
-- back at the end. Prints one PASS/FAIL line per check and fails loudly if any check fails.
--
--   psql -X -v ON_ERROR_STOP=1 -f ops/verify/20261224180000_audit_check.sql
--
-- ENVIRONMENT GUARD: this script mutates real rows (an employee's national_id, an audit row, a
-- tenant row, a platform_admins row) inside the transaction it rolls back. That rollback is the only thing
-- between the script and a real change, so it refuses to run anywhere that looks like the
-- published database. It wants a local copy: a unix-socket connection, a database not named
-- "postgres". Deliberate override for an unusual local setup: set nazra.verify_local = 'on'.
--
-- Checks
--   1  UPDATE on audit_trail is refused by the guard
--   2  DELETE on audit_trail is refused by the guard
--   3  TRUNCATE on audit_trail is refused by the guard
--   4  an ordinary INSERT into audit_trail succeeds
--   5  sensitive columns land masked; credentials cleared; amounts and the rest unchanged
--   6  service_role cannot borrow the retention flag
--   7  authenticated cannot borrow it either, even when it is granted DELETE (the guard, not
--      the missing grant, is what stops it)
--   8  the one dedicated path works: purge_old_audit_records() deletes an old row
--   9  nothing else was touched: no new triggers outside audit_trail, other tables still write
--  10  purge_old_audit_records and audit_trail share one owner (the flag path depends on it)
--  11  purge_old_audit_records is not executable by authenticated or anon
--  12  the read control holds: a non-admin member sees zero audit rows, an admin sees rows
--  15  the install-vs-published drift is closed: no write privilege for a client role on
--      audit_trail, which is the shape the published database has and a repo build does not
--  14  a logged-in member cannot forge an audit row: no INSERT grant, no permissive INSERT
--      policy, and an actual INSERT attempt is refused
--  13  company deletion, on an isolated test tenant created inside this transaction: the row is
--      made visible to the client on purpose (a temporary SELECT policy), and the client DELETE is
--      still refused by the append-only guard on the cascade. Archiving is not part of this package.
--  18  the platform-admin DELETE policy on tenants is gone, asserted on its own
--  19  the retention gate with the shared role absent: it refuses with its own exception instead of
--      crashing on a missing role (the role is renamed inside this transaction, never dropped)
--  16  the redaction map and the historical backfill are one list: every key the map names is
--      actually redacted, and no historical row still carries a readable sensitive value
--  17  a session that is NOT the owner cannot open the retention gate by switching to the owner
--      role: the guard refuses with its own SQLSTATE (P0001), distinct from an ACL refusal (42501)
--
-- NOT COVERED BY THIS SCRIPT, recorded rather than assumed: the application test suite (there is
-- no checkout of the repo here) and a TRUNCATE public.tenants CASCADE run. Neither was run.
--
-- TEST ROLES: checks 6, 7, 8b and 17 create temporary roles (verify_svc, verify_authn, verify_ret,
-- verify_intruder) and use SET SESSION AUTHORIZATION, because a session connected as the owner
-- cannot otherwise stand in for a foreign one. They are created inside the transaction and vanish
-- with the rollback; the script needs to connect as the table owner for that reason.
--
-- THE ACTIVITY_LOGS PACKAGE: the only shared object is the role nazra_retention, and both packages
-- create it idempotently with the same attributes. There is no dependency in either direction: this
-- script reads and writes public.activity_logs nowhere (check 13 builds its own isolated tenant),
-- and it touches no object of the other package. Apply the two in either order.
--
-- Check 12 prints SKIP instead of PASS when the environment has no tenant holding both an admin and
-- a non-admin member. The 21 PASS lines reported for the local restore are that environment's
-- count, not a guarantee for every environment.
--
-- THE ROLE THE RETENTION RUNS AS: either the table owner (postgres) or a member of
-- nazra_retention — NOLOGIN, no privilege on audit_trail at all, EXECUTE on
-- purge_old_audit_records() and nothing else. Check 8 exercises both paths. Name
-- nazra_retention in the runbook as the role the schedule should run as.

do $guard$
declare
  v_host inet;
  v_db text;
begin
  select inet_server_addr() into v_host;
  v_db := current_database();
  raise notice 'verify target: database=%, server_addr=%', v_db, coalesce(host(v_host), 'unix socket');

  if v_host is not null and coalesce(current_setting('nazra.verify_local', true), '') <> 'on' then
    raise exception 'REFUSED: connected over TCP to %. This script must run only on a local test copy; set nazra.verify_local = on only if that TCP server is a local scratch cluster.', host(v_host);
  end if;

  if v_db = 'postgres' then
    raise exception 'REFUSED: the database is named "postgres", the published database name. Point this at the local restore.';
  end if;
end
$guard$;

begin;

do $verify$
declare
  v_fail    text[] := '{}';
  v_n       int;
  v_before  int;
  v_after   int;
  v_row     public.audit_trail;
  v_msg     text;
  v_id      uuid := gen_random_uuid();
  v_target  uuid;
  v_emp     uuid;
  v_after_j jsonb;
  v_fields  text[];
  v_tenant  uuid;
  v_admin   uuid;
  v_member  uuid;
  v_arch    uuid;
  v_arch_member uuid;
  v_other   uuid;
  v_claims  text;
  v_claims_uid uuid;
  v_state   text;
  v_ok      boolean;
begin
  select count(*) into v_before
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid not in ('public.audit_trail'::regclass);

  -- a real row is needed: a row-level trigger never fires on a zero-row statement
  select id into v_target from public.audit_trail limit 1;
  if v_target is null then
    v_target := gen_random_uuid();
    insert into public.audit_trail (id, table_name, record_id, operation)
    values (v_target, '__verify__', gen_random_uuid(), 'INSERT');
  end if;

  -- 1 -----------------------------------------------------------------------
  begin
    update public.audit_trail set operation = operation where id = v_target;
    v_fail := array_append(v_fail, '1 FAIL: UPDATE on audit_trail was allowed'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    if v_msg like '%append-only%' then
      raise notice 'PASS 1: UPDATE refused (%)', v_msg;
    else
      v_fail := array_append(v_fail, format('1 FAIL: UPDATE refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 2 -----------------------------------------------------------------------
  begin
    delete from public.audit_trail where id = v_target;
    v_fail := array_append(v_fail, '2 FAIL: DELETE on audit_trail was allowed'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    if v_msg like '%append-only%' then
      raise notice 'PASS 2: DELETE refused (%)', v_msg;
    else
      v_fail := array_append(v_fail, format('2 FAIL: DELETE refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 3 -----------------------------------------------------------------------
  begin
    truncate public.audit_trail;
    v_fail := array_append(v_fail, '3 FAIL: TRUNCATE on audit_trail was allowed'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    if v_msg like '%append-only%' then
      raise notice 'PASS 3: TRUNCATE refused (%)', v_msg;
    else
      v_fail := array_append(v_fail, format('3 FAIL: TRUNCATE refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 4 + 5 -------------------------------------------------------------------
  begin
    insert into public.audit_trail (
      id, tenant_id, user_id, table_name, record_id, operation,
      before_value, after_value, changed_fields, ip_address)
    values (
      v_id, (select a.tenant_id from public.audit_trail a where a.tenant_id is not null limit 1), null, 'employees', gen_random_uuid(), 'UPDATE',
      '{"national_id":"11111111111111","bank_account":"1111111111111111","base_salary":8000,"name":"موظف"}'::jsonb,
      '{"national_id":"22222222222222","bank_account":"2222222222222222","base_salary":9500,"name":"موظف","backup_codes":["a1b2","c3d4"]}'::jsonb,
      array['national_id','bank_account','base_salary'],
      '203.0.113.9');
    raise notice 'PASS 4: ordinary INSERT into audit_trail succeeded';
  exception when others then
    get stacked diagnostics v_msg = message_text;
    v_fail := array_append(v_fail, format('4 FAIL: ordinary INSERT refused: %s', v_msg)::text);
  end;

  select * into v_row from public.audit_trail where id = v_id;
  if v_row.id is null then
    v_fail := array_append(v_fail, '5 FAIL: the inserted row is not readable'::text);
  else
    if v_row.after_value ->> 'national_id' is distinct from '****2222' then
      v_fail := array_append(v_fail, format('5 FAIL: national_id stored as %s', coalesce(v_row.after_value ->> 'national_id','<null>'))::text);
    elsif v_row.after_value ->> 'bank_account' is distinct from '****2222' then
      v_fail := array_append(v_fail, format('5 FAIL: bank_account stored as %s', coalesce(v_row.after_value ->> 'bank_account','<null>'))::text);
    elsif v_row.before_value ->> 'national_id' is distinct from '****1111' then
      v_fail := array_append(v_fail, format('5 FAIL: before_value national_id stored as %s', coalesce(v_row.before_value ->> 'national_id','<null>'))::text);
    elsif (v_row.after_value -> 'backup_codes') is distinct from 'null'::jsonb then
      v_fail := array_append(v_fail, '5 FAIL: backup_codes were not cleared'::text);
    elsif (v_row.after_value ->> 'base_salary')::numeric is distinct from 9500 then
      v_fail := array_append(v_fail, '5 FAIL: base_salary was altered (it must stay as-is)'::text);
    elsif v_row.after_value ->> 'name' is distinct from 'موظف' then
      v_fail := array_append(v_fail, '5 FAIL: an unrelated column was altered'::text);
    else
      raise notice 'PASS 5: identifiers masked, backup_codes cleared, base_salary and name untouched';
    end if;
  end if;

  -- 6 -----------------------------------------------------------------------
  -- A non-owner SESSION, switched to service_role, with the retention flag set. SET SESSION
  -- AUTHORIZATION is what makes session_user a non-owner here: SET ROLE alone would leave
  -- session_user as this test session's owner role, and the gate would rightly open for it — which
  -- is exactly the hole this gate closed, so the test has to reproduce a real foreign connection.
  begin
    execute 'create role verify_svc nologin';
    execute 'grant service_role to verify_svc';
    execute 'grant delete on public.audit_trail to service_role';
    execute 'create policy verify_tmp_delete_svc on public.audit_trail for delete to service_role using (true)';
    execute 'set session authorization verify_svc';
    execute 'set role service_role';
    perform set_config('nazra.audit_retention', 'on', true);
    delete from public.audit_trail where id = v_id;
    execute 'reset role';
    execute 'reset session authorization';
    v_fail := array_append(v_fail, '6 FAIL: service_role deleted an audit row by setting the retention flag'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    execute 'reset role';
    execute 'reset session authorization';
    perform set_config('nazra.audit_retention', 'off', true);
    if v_msg like '%append-only%' then
      raise notice 'PASS 6: a non-owner session switched to service_role, holding DELETE and the flag, is still refused';
    else
      v_fail := array_append(v_fail, format('6 FAIL: refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 7 -----------------------------------------------------------------------
  -- the same, as authenticated: grant the DELETE it does not have and add the permissive policy a
  -- future change would add, so the guard is the only thing left that can refuse
  begin
    -- resolve the admin BEFORE switching: the lookup tables are RLS-protected, and as authenticated
    -- with no claims yet they would return nothing.
    select ut.user_id into v_claims_uid
      from public.user_tenants ut
      join public.profiles p on p.id = ut.user_id and p.is_active
      join public.user_roles ur on ur.user_id = ut.user_id and ur.role = 'admin'
     where ut.tenant_id = (select a.tenant_id from public.audit_trail a where a.id = v_id)
     limit 1;

    execute 'create role verify_authn nologin';
    execute 'grant authenticated to verify_authn';
    execute 'grant delete on public.audit_trail to authenticated';
    execute 'create policy verify_tmp_delete on public.audit_trail for delete to authenticated using (true)';
    execute 'set session authorization verify_authn';
    execute 'set role authenticated';
    perform set_config('request.jwt.claims',
                       json_build_object('sub', v_claims_uid, 'role', 'authenticated')::text, true);
    perform set_config('nazra.audit_retention', 'on', true);
    delete from public.audit_trail where id = v_id;
    execute 'reset role';
    execute 'reset session authorization';
    v_fail := array_append(v_fail, '7 FAIL: authenticated deleted an audit row once granted DELETE and the flag'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    execute 'reset role';
    execute 'reset session authorization';
    perform set_config('nazra.audit_retention', 'off', true);
    perform set_config('request.jwt.claims', '', true);
    if v_msg like '%append-only%' then
      raise notice 'PASS 7: a non-owner session as authenticated, granted DELETE, with the retention flag, is still refused';
    else
      v_fail := array_append(v_fail, format('7 FAIL: refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 8 -----------------------------------------------------------------------
  -- both retention paths: the owner, and a member of the dedicated nazra_retention role
  begin
    insert into public.audit_trail (
      id, tenant_id, user_id, table_name, record_id, operation,
      before_value, after_value, changed_fields, created_at)
    values (gen_random_uuid(), public.get_current_tenant(), null, 'employees', gen_random_uuid(),
            'UPDATE', '{}'::jsonb, '{}'::jsonb, '{}'::text[], now() - interval '400 days');
    -- path 1: the owner. The gate reads session_user, so this session has to really be the owner —
    -- which it is: the verify script connects as the owner of the local restore.
    perform public.purge_old_audit_records();
    select count(*) into v_n from public.audit_trail where created_at < now() - interval '365 days';
    if v_n = 0 then
      raise notice 'PASS 8: the owner ran purge_old_audit_records() and the old row went through the dedicated path';
    else
      v_fail := array_append(v_fail, format('8 FAIL: %s old row(s) survived the owner-run purge', v_n)::text);
    end if;

    -- path 2: a member of nazra_retention — not the owner, no privileges on the table, EXECUTE on
    -- the retention function only. This is the role a schedule should run as.
    insert into public.audit_trail (
      id, tenant_id, user_id, table_name, record_id, operation,
      before_value, after_value, changed_fields, created_at)
    values (gen_random_uuid(), public.get_current_tenant(), null, 'employees', gen_random_uuid(),
            'UPDATE', '{}'::jsonb, '{}'::jsonb, '{}'::text[], now() - interval '400 days');
    execute 'create role verify_ret nologin';
    execute 'grant nazra_retention to verify_ret';
    execute 'set session authorization verify_ret';
    -- membership is not the question: a member can hold a direct grant from somewhere else, and
    -- then the retention role would be a write path. Ask as the member itself (current_user is
    -- verify_ret here), not about the role it belongs to.
    if has_table_privilege(current_user, 'public.audit_trail', 'INSERT')
       or has_table_privilege(current_user, 'public.audit_trail', 'UPDATE')
       or has_table_privilege(current_user, 'public.audit_trail', 'DELETE')
       or has_table_privilege(current_user, 'public.audit_trail', 'TRUNCATE') then
      v_fail := array_append(v_fail, '8b FAIL: a member of nazra_retention holds a direct write privilege on audit_trail'::text);
    end if;
    perform public.purge_old_audit_records();
    execute 'reset session authorization';
    select count(*) into v_n from public.audit_trail where created_at < now() - interval '365 days';
    if v_n = 0 then
      raise notice 'PASS 8b: a member of nazra_retention, which is not the owner and holds no privilege on the table, ran the same purge';
    else
      v_fail := array_append(v_fail, format('8b FAIL: %s old row(s) survived the member-run purge', v_n)::text);
    end if;
  exception when others then
    get stacked diagnostics v_msg = message_text;
    execute 'reset role';
    execute 'reset session authorization';
    v_fail := array_append(v_fail, format('8 FAIL: the retention path raised: %s', v_msg)::text);
  end;

  -- 9 -----------------------------------------------------------------------
  select count(*) into v_after
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid not in ('public.audit_trail'::regclass);
  if v_after <> v_before then
    v_fail := array_append(v_fail, format('9 FAIL: trigger count outside audit_trail moved %s -> %s', v_before, v_after)::text);
  else
    begin
      update public.company_settings set phone = phone
       where id = (select id from public.company_settings limit 1);
      raise notice 'PASS 9: trigger count outside audit_trail unchanged, and other tables still accept writes';
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_fail := array_append(v_fail, format('9 FAIL: a write on another table broke: %s', v_msg)::text);
    end;
  end if;

  -- 10 ----------------------------------------------------------------------
  select pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner) into v_ok
    from pg_proc p, pg_class c
   where p.oid = 'public.purge_old_audit_records()'::regprocedure
     and c.oid = 'public.audit_trail'::regclass;
  if v_ok then
    raise notice 'PASS 10: purge_old_audit_records and audit_trail share one owner';
  else
    v_fail := array_append(v_fail, '10 FAIL: purge_old_audit_records and audit_trail have different owners'::text);
  end if;

  -- 11 ----------------------------------------------------------------------
  if has_function_privilege('authenticated', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('service_role', 'public.purge_old_audit_records()', 'EXECUTE') then
    v_fail := array_append(v_fail, '11 FAIL: a non-owner role can execute purge_old_audit_records'::text);
  elsif not exists (select 1 from pg_roles where rolname = 'nazra_retention'
                      and not rolcanlogin and not rolinherit) then
    v_fail := array_append(v_fail, '11 FAIL: nazra_retention is missing, can log in, or inherits privileges (the catalogue must say NOLOGIN + NOINHERIT)'::text);
  elsif has_table_privilege('nazra_retention', 'public.audit_trail', 'INSERT')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'UPDATE')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'DELETE')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'TRUNCATE')
     or has_table_privilege('nazra_retention', 'public.audit_trail', 'SELECT') then
    v_fail := array_append(v_fail, '11 FAIL: nazra_retention holds a privilege on audit_trail; it must hold none'::text);
  elsif not has_function_privilege('nazra_retention', 'public.purge_old_audit_records()', 'EXECUTE') then
    v_fail := array_append(v_fail, '11 FAIL: nazra_retention cannot execute the retention function'::text);
  else
    raise notice 'PASS 11: purge_old_audit_records is executable only by the owner and nazra_retention (NOLOGIN, zero privileges on audit_trail)';
  end if;

  -- 12 ----------------------------------------------------------------------
  select a.tenant_id into v_tenant
    from public.audit_trail a
   where a.tenant_id is not null
   group by a.tenant_id
   order by count(*) desc
   limit 1;

  select ut.user_id into v_admin
    from public.user_tenants ut
    join public.profiles p on p.id = ut.user_id and p.is_active
    join public.user_roles ur on ur.user_id = ut.user_id and ur.role = 'admin'
   where ut.tenant_id = v_tenant and ut.is_default
   limit 1;

  select ut.user_id into v_member
    from public.user_tenants ut
    join public.profiles p on p.id = ut.user_id and p.is_active
   where ut.tenant_id = v_tenant and ut.is_default
     and not exists (select 1 from public.user_roles ur
                      where ur.user_id = ut.user_id and ur.role = 'admin')
   limit 1;

  if v_tenant is null or v_admin is null or v_member is null then
    raise notice 'SKIP 12: no tenant with both an admin and a non-admin member to test the read policy';
  else
    execute 'set local role authenticated';
    perform set_config('request.jwt.claims', json_build_object('sub', v_member, 'role', 'authenticated')::text, true);
    select count(*) into v_n from public.audit_trail where tenant_id = v_tenant;
    execute 'reset role';
    if v_n <> 0 then
      v_fail := array_append(v_fail, format('12 FAIL: a non-admin member can read %s audit row(s)', v_n)::text);
    else
      execute 'set local role authenticated';
      perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
      select count(*) into v_after from public.audit_trail where tenant_id = v_tenant;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true);
      if v_after = 0 then
        v_fail := array_append(v_fail, '12 FAIL: an admin member cannot read the tenant audit rows either'::text);
      else
        raise notice 'PASS 12: non-admin sees 0 audit rows, admin sees % of them', v_after;
      end if;
    end if;
    perform set_config('request.jwt.claims', '', true);
  end if;

  -- 13 ----------------------------------------------------------------------
  -- An ISOLATED test tenant, created inside this transaction, with exactly the relations this
  -- check needs: one audit row and nothing else. Picking an existing tenant would let another FK
  -- (approval_requests, customer_contacts, payment_promises, activity_logs) refuse the delete with
  -- 23503 before the guard is ever reached, and the check would pass for the wrong reason. Because
  -- this tenant has no other rows, the only thing that can refuse the delete is the guard on the
  -- audit_trail cascade.
  begin
    insert into public.tenants (id, name, slug, is_active)
    values (gen_random_uuid(), 'verify isolated tenant',
            'verify-' || substr(gen_random_uuid()::text, 1, 8), true)
    returning id into v_arch;

    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation,
                                    before_value, after_value, changed_fields)
    values (v_arch, null, 'employees', gen_random_uuid(), 'UPDATE',
            '{}'::jsonb, '{}'::jsonb, '{}'::text[]);

    -- any real member, for the claims the client path reads
    select ut.user_id into v_arch_member
      from public.user_tenants ut
      join public.profiles p on p.id = ut.user_id and p.is_active
     limit 1;

    -- The point of this check: make the tenant row VISIBLE to the client on purpose. Without that a
    -- refusal proves nothing, because RLS could simply have hidden the row. With the row visible
    -- and a DELETE policy and grant in place, the only thing left that can refuse is the
    -- append-only guard on the audit_trail cascade, which is the real defence.
    execute 'create policy verify_tmp_tenant_select on public.tenants for select to authenticated using (true)';
    execute 'create policy verify_tmp_tenant_delete on public.tenants for delete to authenticated using (true)';
    execute 'grant delete on public.tenants to authenticated';
    execute 'set local role authenticated';
    perform set_config('request.jwt.claims',
                       json_build_object('sub', v_arch_member, 'role', 'authenticated')::text, true);

    select count(*) into v_n from public.tenants where id = v_arch;
    if v_n = 0 then
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true);
      v_fail := array_append(v_fail, '13 FAIL: the temporary SELECT policy did not make the tenant row visible to the client, so the check proves nothing'::text);
    else
      begin
        delete from public.tenants where id = v_arch;
        execute 'reset role';
        perform set_config('request.jwt.claims', '', true);
        if exists (select 1 from public.tenants where id = v_arch) then
          v_fail := array_append(v_fail, '13 FAIL: the delete matched no row and raised nothing'::text);
        else
          v_fail := array_append(v_fail, '13 FAIL: an authenticated client deleted a tenant'::text);
        end if;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        execute 'reset role';
        perform set_config('request.jwt.claims', '', true);
        if not exists (select 1 from public.tenants where id = v_arch) then
          v_fail := array_append(v_fail, '13 FAIL: the delete raised but the row is gone'::text);
        elsif v_msg like '%append-only%' then
          raise notice 'PASS 13: on an isolated tenant the row was visible to the client, a DELETE policy and grant were in place, and the delete was still refused by the append-only guard on the cascade — %', v_msg;
        else
          v_fail := array_append(v_fail, format('13 FAIL: refused for the wrong reason (not the guard): %s', v_msg)::text);
        end if;
      end;
    end if;
  exception when others then
    get stacked diagnostics v_msg = message_text;
    execute 'reset role';
    perform set_config('request.jwt.claims', '', true);
    v_fail := array_append(v_fail, format('13 FAIL: the check itself broke: %s', v_msg)::text);
  end;

  -- 18 ----------------------------------------------------------------------
  -- the policy removal is asserted on its own, not as a footnote to check 13: it holds whether or
  -- not the delete could be attempted, and the migration is what removes it
  if exists (select 1 from pg_policy
              where polrelid = 'public.tenants'::regclass
                and polcmd = 'd'
                and polname = 'Platform admins can delete tenants') then
    v_fail := array_append(v_fail, '18 FAIL: the platform-admin DELETE policy on tenants is still there'::text);
  else
    raise notice 'PASS 18: the platform-admin DELETE policy on public.tenants is gone (asserted independently of check 13)';
  end if;

  -- 14 ----------------------------------------------------------------------
  -- a logged-in member cannot forge an audit row, and the check proves WHICH lock refused it.
  begin
    if has_table_privilege('authenticated', 'public.audit_trail', 'INSERT') then
      v_fail := array_append(v_fail, '14 FAIL: authenticated holds INSERT on audit_trail'::text);
    elsif exists (select 1 from pg_policy
                   where polrelid = 'public.audit_trail'::regclass
                     and polcmd = 'a' and polpermissive) then
      v_fail := array_append(v_fail, '14 FAIL: audit_trail has a permissive INSERT policy'::text);
    else
      -- a real identity and a real tenant: an empty sub or a tenant that does not exist would make
      -- the attempt fail for an unrelated reason and still look like a pass
      select ut.user_id, ut.tenant_id into v_claims_uid, v_tenant
        from public.user_tenants ut
        join public.profiles p on p.id = ut.user_id and p.is_active
        join public.user_roles ur on ur.user_id = ut.user_id and ur.role = 'admin'
        join public.tenants t on t.id = ut.tenant_id and t.is_active
       order by ut.tenant_id
       limit 1;

      if v_claims_uid is null or v_tenant is null then
        v_fail := array_append(v_fail, '14 FAIL: no active admin membership to attempt the insert as, so the attempt would have failed for the wrong reason'::text);
      else
        -- anon is not authenticated at all: it must be refused at the privilege as well, not only
        -- reported as missing by has_table_privilege above
        begin
          execute 'set local role anon';
          insert into public.audit_trail (tenant_id, table_name, record_id, operation)
          values (v_tenant, 'invoices', gen_random_uuid(), 'INSERT');
          execute 'reset role';
          v_fail := array_append(v_fail, '14b FAIL: anon inserted a forged audit row'::text);
        exception when others then
          get stacked diagnostics v_msg = message_text;
          execute 'reset role';
          if v_msg like '%permission denied for table audit_trail%' then
            raise notice 'PASS 14b: anon was refused at the privilege too — %', v_msg;
          else
            v_fail := array_append(v_fail, format('14b FAIL: anon was refused for an unrelated reason: %s', v_msg)::text);
          end if;
        end;
        begin
          execute 'set local role authenticated';
          perform set_config('request.jwt.claims',
                             json_build_object('sub', v_claims_uid, 'role', 'authenticated')::text, true);
          insert into public.audit_trail (tenant_id, table_name, record_id, operation)
          values (v_tenant, 'invoices', gen_random_uuid(), 'INSERT');
          execute 'reset role';
          perform set_config('request.jwt.claims', '', true);
          v_fail := array_append(v_fail, '14 FAIL: authenticated inserted a forged audit row'::text);
        exception when others then
          get stacked diagnostics v_msg = message_text;
          execute 'reset role';
          perform set_config('request.jwt.claims', '', true);
          if v_msg like '%permission denied for table audit_trail%' then
            raise notice 'PASS 14: refused at the privilege, before RLS was consulted — %', v_msg;
          elsif v_msg like '%row-level security%' then
            v_fail := array_append(v_fail, format('14 FAIL: refused at RLS, not at the privilege, so a write grant exists: %s', v_msg)::text);
          else
            v_fail := array_append(v_fail, format('14 FAIL: refused for an unrelated reason: %s', v_msg)::text);
          end if;
        end;
      end if;
    end if;
  end;

  -- 15 ----------------------------------------------------------------------
  if has_table_privilege('authenticated', 'public.audit_trail', 'INSERT')
        or has_table_privilege('authenticated', 'public.audit_trail', 'UPDATE')
        or has_table_privilege('authenticated', 'public.audit_trail', 'DELETE')
        or has_table_privilege('authenticated', 'public.audit_trail', 'TRUNCATE') then
    v_fail := array_append(v_fail, '15 FAIL: authenticated holds a write privilege on audit_trail'::text);
  elsif has_table_privilege('anon', 'public.audit_trail', 'INSERT')
        or has_table_privilege('anon', 'public.audit_trail', 'UPDATE')
        or has_table_privilege('anon', 'public.audit_trail', 'DELETE')
        or has_table_privilege('anon', 'public.audit_trail', 'TRUNCATE') then
    v_fail := array_append(v_fail, '15 FAIL: anon holds a write privilege on audit_trail'::text);
  elsif exists (select 1
                  from pg_class c,
                       aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                 where c.oid = 'public.audit_trail'::regclass
                   and a.grantee = 0
                   and a.privilege_type in ('INSERT','UPDATE','DELETE','TRUNCATE')) then
    v_fail := array_append(v_fail, '15 FAIL: PUBLIC holds a write privilege on audit_trail (every role inherits it)'::text);
  else
    raise notice 'PASS 15: no write privilege for authenticated, anon or PUBLIC on audit_trail (the repo-built shape grants them; this package revokes them, so both shapes match)';
  end if;

  -- 16 ----------------------------------------------------------------------
  -- the map and the backfill are one list, and it is complete
  begin
    if array_length(public.audit_sensitive_keys(), 1) is distinct from 33 then
      v_fail := array_append(v_fail, format('16 FAIL: the sensitive key list has %s entries, expected 33',
                                            coalesce(array_length(public.audit_sensitive_keys(), 1), 0))::text);
    else
      -- every key the map names must actually be redacted by the function, not just listed
      select count(*) into v_n
        from unnest(public.audit_sensitive_keys()) as k(key)
       where public.audit_redact_row(jsonb_build_object(k.key, 'ABCDEFGH1234')) ->> k.key
             is not distinct from 'ABCDEFGH1234';
      if v_n > 0 then
        v_fail := array_append(v_fail, format('16 FAIL: %s key(s) are in the map but not redacted by audit_redact_row', v_n)::text);
      else
        -- and no historical row may still carry a readable value for any of them.
        -- EXISTS: the question is only whether one survived, so the scan stops at the first.
        -- LIMIT OF THIS CHECK: top-level keys only. A sensitive value nested inside an object or an
        -- array under another key is not covered by the map, and not seen here.
        if exists (
             select 1
               from public.audit_trail a
              cross join lateral (values (a.before_value), (a.after_value)) as v(j)
              cross join lateral unnest(public.audit_sensitive_keys()) as k(key)
              where v.j ? k.key
                and (v.j -> k.key) <> 'null'::jsonb
                and (jsonb_typeof(v.j -> k.key) <> 'string' or (v.j ->> k.key) not like '****%')) then
          v_fail := array_append(v_fail, '16 FAIL: a readable sensitive value survived the backfill'::text);
        else
          select count(*) into v_before
            from public.audit_trail a
           where a.before_value ?| public.audit_sensitive_keys()
              or a.after_value  ?| public.audit_sensitive_keys();
          raise notice 'PASS 16: one list of % keys, every one of them redacted, and all % row(s) that carry a sensitive key are masked or dropped',
                       array_length(public.audit_sensitive_keys(), 1), v_before;
        end if;
      end if;
    end if;
  end;

  -- 17 ----------------------------------------------------------------------
  -- The measured hole: SET ROLE changes current_user, so a session connected as something else could
  -- switch to the table owner, set the retention flag, and the gate would open. This reproduces it
  -- with SET SESSION AUTHORIZATION (which moves session_user too, exactly like a real connection as
  -- that role) and then SET ROLE postgres, and requires the guard to refuse with P0001 — the guard's
  -- own code, not the ACL's 42501.
  begin
    execute 'create role verify_intruder nologin';
    execute 'grant postgres to verify_intruder';
    execute 'set session authorization verify_intruder';
    execute 'set role postgres';
    perform set_config('nazra.audit_retention', 'on', true);
    delete from public.audit_trail where id = v_id;
    execute 'reset role';
    execute 'reset session authorization';
    v_fail := array_append(v_fail, '17 FAIL: a non-owner session switched to the owner role and deleted an audit row'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text, v_state = returned_sqlstate;
    execute 'reset role';
    execute 'reset session authorization';
    perform set_config('nazra.audit_retention', 'off', true);
    if v_state = 'P0001' and v_msg like '%append-only%' then
      raise notice 'PASS 17: a non-owner session that switched to the owner role was refused by the guard itself (SQLSTATE P0001, not the ACL 42501) — %', v_msg;
    else
      v_fail := array_append(v_fail, format('17 FAIL: refused with SQLSTATE %s instead of the guard code P0001: %s', v_state, v_msg)::text);
    end if;
  end;

  -- 19 ----------------------------------------------------------------------
  -- the gate with the retention role ABSENT, without deleting the shared role: it is renamed inside
  -- this transaction and renamed back, so nothing outside sees it gone. A non-owner session that
  -- switches to the owner role must still be refused by the guard itself — not by "role does not
  -- exist", which would mean the gate crashed instead of refusing.
  begin
    execute 'alter role nazra_retention rename to nazra_retention_verify_tmp';
    execute 'create role verify_intruder2 nologin';
    execute 'grant postgres to verify_intruder2';
    execute 'set session authorization verify_intruder2';
    execute 'set role postgres';
    perform set_config('nazra.audit_retention', 'on', true);
    delete from public.audit_trail where id = v_id;
    execute 'reset role';
    execute 'reset session authorization';
    execute 'alter role nazra_retention_verify_tmp rename to nazra_retention';
    v_fail := array_append(v_fail, '19 FAIL: with the retention role absent, a non-owner session deleted an audit row'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text, v_state = returned_sqlstate;
    execute 'reset role';
    execute 'reset session authorization';
    begin
      execute 'alter role nazra_retention_verify_tmp rename to nazra_retention';
    exception when others then
      null;  -- already renamed back, or the rename never happened
    end;
    if v_state = 'P0001' and v_msg like '%append-only%' then
      raise notice 'PASS 19: with the retention role absent (renamed away for this transaction), the gate still refused with its own exception — %', v_msg;
    elsif v_msg like '%role%does not exist%' then
      v_fail := array_append(v_fail, format('19 FAIL: the gate raised a role-does-not-exist error instead of refusing: %s', v_msg)::text);
    else
      v_fail := array_append(v_fail, format('19 FAIL: refused for an unexpected reason: %s', v_msg)::text);
    end if;
  end;

  -- every check above catches its own errors and records them; the run never stops at the first
  -- failure, so one pass shows the whole picture
  -- 19 numbered checks; 8b and 14b are sub-checks of 8 and 14, so a clean run prints 21 PASS lines.
  -- Nothing was removed to get here: check 18 (the tenant DELETE policy, asserted on its own) and
  -- check 19 (the gate with the shared role absent) were added to the earlier eighteen.
  raise notice 'VERIFY SUMMARY: 19 numbered checks (21 PASS lines; 8b and 14b are sub-checks of 8 and 14), % failure(s)',
               coalesce(array_length(v_fail, 1), 0);

  if array_length(v_fail, 1) is not null then
    raise exception 'VERIFY FAILED: %', array_to_string(v_fail, ' | ');
  end if;
  raise notice 'VERIFY OK: every check passed (transaction rolled back, nothing kept)';
end
$verify$;

rollback;
