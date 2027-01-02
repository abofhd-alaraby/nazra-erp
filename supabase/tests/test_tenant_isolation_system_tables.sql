-- Two-direction test for the three system-written audit tables.
--   1) isolation: a client of company A sees no row of company B, and its write is
--      refused — these tables have no client write path at all.
--   2) the owning path still works: rows are written, the company they belong to is
--      recorded, and a company id that does not exist is refused.
-- One transaction, rolled back: it leaves nothing behind.
begin;

do $t$
declare
  a uuid := '00000000-0000-4000-8000-0000000000a1';
  b uuid := '00000000-0000-4000-8000-0000000000b1';
  ua uuid := '00000000-0000-4000-8000-0000000000a2';
  seen bigint;
  denied boolean;
  flag boolean;
  bogus uuid := '00000000-0000-4000-8000-0000000000ff';
begin
  insert into public.tenants (id, name, slug) values (a, 'ISO A', 'iso-a'), (b, 'ISO B', 'iso-b');
  insert into auth.users (id, email) values (ua, 'a@iso.test');
  insert into public.user_tenants (user_id, tenant_id) values (ua, a);

  insert into public.invite_redemption_attempts (tenant_id, email, outcome, detail)
    values (b, 'b@iso.test', 'rejected', 'seed');
  insert into public.repair_metrics_snapshot (phase, metric, tenant_id, value)
    values ('before', 'iso', b, 1);
  insert into public.app_denial_log (tenant_id, sqlstate, table_name, operation, message)
    values (b, '42501', 'invoices', 'insert', 'seed');

  -- direction 1: company A as an authenticated client
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', ua, 'role', 'authenticated')::text, true);

  execute 'select count(*) from public.invite_redemption_attempts where tenant_id = $1' into seen using b;
  if seen <> 0 then raise exception 'ISOLATION: invite_redemption_attempts exposed % row(s) of company B', seen; end if;
  execute 'select count(*) from public.app_denial_log where tenant_id = $1' into seen using b;
  if seen <> 0 then raise exception 'ISOLATION: app_denial_log exposed % row(s) of company B', seen; end if;
  denied := false;
  begin
    execute 'select count(*) from public.repair_metrics_snapshot where tenant_id = $1' into seen using b;
  exception when insufficient_privilege then denied := true;
  end;
  if not denied and seen <> 0 then
    raise exception 'ISOLATION: repair_metrics_snapshot exposed % row(s) of company B', seen;
  end if;

  foreach flag in array array[true] loop end loop;
  denied := false;
  begin
    execute format('insert into public.invite_redemption_attempts (tenant_id, outcome) values (%L, %L)', a, 'rejected');
  exception when insufficient_privilege then denied := true;
  end;
  if not denied then raise exception 'ISOLATION: a client wrote invite_redemption_attempts'; end if;

  denied := false;
  begin
    execute format('insert into public.app_denial_log (tenant_id, sqlstate) values (%L, %L)', a, '42501');
  exception when insufficient_privilege then denied := true;
  end;
  if not denied then raise exception 'ISOLATION: a client wrote app_denial_log'; end if;

  denied := false;
  begin
    execute format('insert into public.repair_metrics_snapshot (phase, metric, tenant_id, value) values (%L, %L, %L, 1)', 'before', 'iso', a);
  exception when insufficient_privilege then denied := true;
  end;
  if not denied then raise exception 'ISOLATION: a client wrote repair_metrics_snapshot'; end if;
  perform set_config('role', 'none', true);

  -- direction 2: the owning path
  insert into public.invite_redemption_attempts (tenant_id, email, outcome) values (a, 'a@iso.test', 'rejected');
  insert into public.repair_metrics_snapshot (phase, metric, tenant_id, value) values ('after', 'iso', a, 2);
  insert into public.app_denial_log (tenant_id, sqlstate, table_name) values (a, '42501', 'invoices');

  select count(*) into seen from public.invite_redemption_attempts where tenant_id = a;
  if seen <> 1 then raise exception 'OWN PATH: invite_redemption_attempts holds % row(s) for company A, expected 1', seen; end if;
  select count(*) into seen from public.repair_metrics_snapshot where tenant_id = a;
  if seen <> 1 then raise exception 'OWN PATH: repair_metrics_snapshot holds % row(s) for company A, expected 1', seen; end if;
  select count(*) into seen from public.app_denial_log where tenant_id = a;
  if seen <> 1 then raise exception 'OWN PATH: app_denial_log holds % row(s) for company A, expected 1', seen; end if;

  select tenant_unresolved into flag from public.invite_redemption_attempts where tenant_id = a;
  if flag then raise exception 'OWN PATH: tenant_unresolved says unresolved for a row that names a company'; end if;
  select tenant_unresolved into flag from public.repair_metrics_snapshot where tenant_id = a;
  if flag then raise exception 'OWN PATH: tenant_unresolved says unresolved for a row that names a company'; end if;

  -- a company that does not exist is refused, not stored as a free-form uuid
  denied := false;
  begin
    insert into public.app_denial_log (tenant_id, sqlstate) values (bogus, '42501');
  exception when foreign_key_violation then denied := true;
  end;
  if not denied then raise exception 'OWN PATH: app_denial_log accepted a tenant_id that names no company'; end if;

  raise notice 'PASS: isolation holds and the owning path works on the three system-written tables';
end
$t$;

rollback;
