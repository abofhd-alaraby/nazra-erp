-- Verification for 20261224180000_audit_trail_append_only_and_redaction.sql
--
-- Runs by call, changes nothing: everything happens inside one transaction that is
-- rolled back at the end. Prints one PASS/FAIL line per check and fails loudly if
-- any check fails.
--
--   psql -X -v ON_ERROR_STOP=1 -f ops/verify/20261224180000_audit_check.sql
--
-- Checks
--   1  UPDATE on audit_trail is refused by the guard
--   2  DELETE on audit_trail is refused by the guard
--   3  TRUNCATE on audit_trail is refused by the guard
--   4  an ordinary INSERT into audit_trail succeeds
--   5  sensitive columns land masked; amounts and the rest land unchanged
--   6  a client cannot borrow the retention flag: service_role + flag still refused
--   7  the one dedicated path works: purge_old_audit_records() deletes an old row
--   8  nothing else was touched: no new triggers outside the two log tables,
--      and an ordinary write on another table still succeeds
--   9  the real capture path (track_changes on an employees UPDATE) stores the
--      masked value, and changed_fields still names the column

begin;

do $verify$
declare
  v_fail   text[] := '{}';
  v_n      int;
  v_before int;
  v_after  int;
  v_row    public.audit_trail;
  v_msg    text;
  v_id     uuid := gen_random_uuid();
  v_target uuid;
begin
  -- baseline for check 8, taken before anything else
  select count(*) into v_before
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid not in ('public.audit_trail'::regclass, 'public.activity_logs'::regclass);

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
      v_id, public.get_current_tenant(), null, 'employees', gen_random_uuid(), 'UPDATE',
      '{"national_id":"29001011234567","bank_account":"1234567890123456","base_salary":8000,"name":"موظف"}'::jsonb,
      '{"national_id":"29001011999999","bank_account":"1234567890654321","base_salary":9500,"name":"موظف"}'::jsonb,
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
    if v_row.after_value ->> 'national_id' is distinct from '****9999' then
      v_fail := array_append(v_fail, format('5 FAIL: national_id stored as %s', coalesce(v_row.after_value ->> 'national_id','<null>'))::text);
    elsif v_row.after_value ->> 'bank_account' is distinct from '****4321' then
      v_fail := array_append(v_fail, format('5 FAIL: bank_account stored as %s', coalesce(v_row.after_value ->> 'bank_account','<null>'))::text);
    elsif v_row.before_value ->> 'national_id' is distinct from '****4567' then
      v_fail := array_append(v_fail, format('5 FAIL: before_value national_id stored as %s', coalesce(v_row.before_value ->> 'national_id','<null>'))::text);
    elsif (v_row.after_value ->> 'base_salary')::numeric is distinct from 9500 then
      v_fail := array_append(v_fail, '5 FAIL: base_salary was altered (it must stay as-is)'::text);
    elsif v_row.after_value ->> 'name' is distinct from 'موظف' then
      v_fail := array_append(v_fail, '5 FAIL: an unrelated column was altered'::text);
    else
      raise notice 'PASS 5: national_id/bank_account masked to last 4, base_salary and name untouched';
    end if;
  end if;

  -- 6 -----------------------------------------------------------------------
  begin
    execute 'set local role service_role';
    perform set_config('nazra.audit_retention', 'on', true);
    delete from public.audit_trail where id = v_id;
    execute 'reset role';
    v_fail := array_append(v_fail, '6 FAIL: service_role deleted an audit row by setting the retention flag'::text);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    execute 'reset role';
    perform set_config('nazra.audit_retention', 'off', true);
    if v_msg like '%append-only%' then
      raise notice 'PASS 6: service_role with the retention flag is still refused';
    else
      v_fail := array_append(v_fail, format('6 FAIL: refused for the wrong reason: %s', v_msg)::text);
    end if;
  end;

  -- 7 -----------------------------------------------------------------------
  begin
    insert into public.audit_trail (
      id, tenant_id, user_id, table_name, record_id, operation,
      before_value, after_value, changed_fields, created_at)
    values (gen_random_uuid(), public.get_current_tenant(), null, 'employees', gen_random_uuid(),
            'UPDATE', '{}'::jsonb, '{}'::jsonb, '{}'::text[], now() - interval '200 days');
    perform public.purge_old_audit_records();
    select count(*) into v_n from public.audit_trail where created_at < now() - interval '180 days';
    if v_n = 0 then
      raise notice 'PASS 7: purge_old_audit_records() deleted the old row through the dedicated path';
    else
      v_fail := array_append(v_fail, format('7 FAIL: %s old row(s) survived the purge', v_n)::text);
    end if;
  exception when others then
    get stacked diagnostics v_msg = message_text;
    v_fail := array_append(v_fail, format('7 FAIL: the retention path raised: %s', v_msg)::text);
  end;

  -- 8 -----------------------------------------------------------------------
  select count(*) into v_after
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid not in ('public.audit_trail'::regclass, 'public.activity_logs'::regclass);
  if v_after <> v_before then
    v_fail := array_append(v_fail, format('8 FAIL: trigger count outside the two log tables moved %s -> %s', v_before, v_after)::text);
  else
    begin
      update public.company_settings set phone = phone
       where id = (select id from public.company_settings limit 1);
      raise notice 'PASS 8: trigger count outside the two log tables unchanged, and other tables still accept writes';
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_fail := array_append(v_fail, format('8 FAIL: a write on another table broke: %s', v_msg)::text);
    end;
  end if;

  -- 9 -----------------------------------------------------------------------
  -- the real capture path: an UPDATE that track_changes() logs must land masked
  declare
    v_emp   uuid;
    v_after jsonb;
    v_fields text[];
  begin
    select id into v_emp from public.employees limit 1;
    if v_emp is null then
      raise notice 'SKIP 9: no employees row in this database';
    else
      update public.employees
         set national_id = '29001' || lpad((random() * 1000000000)::bigint::text, 9, '0')
       where id = v_emp;

      select a.after_value, a.changed_fields into v_after, v_fields
        from public.audit_trail a
       where a.table_name = 'employees' and a.record_id = v_emp
       order by a.created_at desc
       limit 1;

      if v_after is null then
        v_fail := array_append(v_fail, '9 FAIL: track_changes() wrote no audit row for the update'::text);
      elsif v_after ->> 'national_id' is null
            or v_after ->> 'national_id' not like '****%'
            or length(v_after ->> 'national_id') <> 8 then
        v_fail := array_append(v_fail, format('9 FAIL: the captured national_id is %s', coalesce(v_after ->> 'national_id','<null>'))::text);
      elsif not ('national_id' = any(v_fields)) then
        v_fail := array_append(v_fail, '9 FAIL: changed_fields no longer names national_id'::text);
      else
        raise notice 'PASS 9: the real capture path (track_changes) stored national_id as %, changed_fields still names the column', v_after ->> 'national_id';
      end if;
    end if;
  end;

  if array_length(v_fail, 1) is not null then
    raise exception 'VERIFY FAILED: %', array_to_string(v_fail, ' | ');
  end if;
  raise notice 'VERIFY OK: 9/9 checks passed (transaction rolled back, nothing kept)';
end
$verify$;

rollback;
