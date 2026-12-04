-- UI-path matrix against the live parent trigger (FIX-088, log-only). Runs in ROLLBACK, ZZ-CTRL rows in the test tenant only.
-- For each of the 8 document tables and each role (sales, accountant, admin, warehouse): create, edit, and every status change the UI can issue
-- (direct table writes as the signed-in user, the same path PostgREST uses). Each action is wrapped so a denial is recorded, not fatal.
-- Output 1: outcome per action. Output 2: private.state_log grouped by verdict. Output 3: the actual rows behind every would_reject_*.
-- Re-run after any guard change. Written 2026-12-04.
begin;
create temp table sc(i serial, tbl text, role text, op text, outcome text, lo bigint, hi bigint);
grant all on sc to public; grant all on sc_i_seq to public;
do $$
declare
  T constant uuid := 'a0000000-0000-0000-0000-000000000001';
  CUST constant uuid := 'dae3d5e0-d592-4866-b1c5-6096f3f49c86';
  SUP constant uuid := '0fe3242f-17f5-455f-98c9-439a171d2725';
  WH constant uuid := '33b85930-46b4-4473-bde9-0ea15a92c21e';
  roles text[][] := array[['sales','342bf2d6-cc17-4fec-b27f-e83c767912ea'],['accountant','61f80fbb-3081-4a56-8a67-5c246efb2721'],['admin','f8460ec5-42df-4b3e-822c-7e1acb9e1be2'],['warehouse','40d32370-ce7b-40f4-86f4-392690e549bf']];
  tabs jsonb := '{
   "invoices":{"num":"invoice_number","party":"customer_id","p":"c","ladder":["approved","completed","cancelled"]},
   "purchase_invoices":{"num":"invoice_number","party":"supplier_id","p":"s","ladder":["posted","paid","cancelled"]},
   "goods_receipts":{"num":"receipt_number","party":"supplier_id","p":"s","wh":true,"ladder":["posted","cancelled"]},
   "delivery_notes":{"num":"delivery_number","party":"customer_id","p":"c","wh":true,"ladder":["in_transit","delivered","cancelled"]},
   "sales_orders":{"num":"order_number","party":"customer_id","p":"c","ladder":["approved","completed","cancelled"]},
   "purchase_orders":{"num":"order_number","party":"supplier_id","p":"s","ladder":["approved","completed","cancelled"]},
   "quotations":{"num":"quotation_number","party":"customer_id","p":"c","ladder":["approved","completed","cancelled"]},
   "quotes":{"num":"quote_number","party":"customer_id","p":"c","ladder":["sent","accepted","converted","rejected"]}}';
  tb text; cfg jsonb; r int; rl text; uid text; st text; did uuid; lo bigint; ok text; sql text; n int := 0; rc int;
  hasupd boolean; cols text; vals text;
begin
  for tb, cfg in select * from jsonb_each(tabs) loop
    select exists(select 1 from information_schema.columns where table_schema='public' and table_name=tb and column_name='updated_at') into hasupd;
    cols := format('tenant_id,%s,%s,status', cfg->>'num', cfg->>'party') || case when cfg ? 'wh' then ',warehouse_id' else '' end;
    for r in 1..4 loop
      rl := roles[r][1]; uid := roles[r][2];
      -- CREATE as the role
      perform set_config('request.jwt.claims', json_build_object('sub',uid,'role','authenticated')::text, true);
      select coalesce(max(id),0) into lo from private.state_log;
      begin
        execute 'set local role authenticated';
        vals := format('%L,%L,%L,''draft''', T, 'ZZ-CTRL-'||tb||'-'||rl||'-c', case cfg->>'p' when 'c' then CUST else SUP end) || case when cfg ? 'wh' then format(',%L',WH) else '' end;
        execute format('insert into public.%I(%s) values (%s)', tb, cols, vals);
        ok := 'ok';
      exception when others then ok := 'ERR '||sqlstate||' '||left(sqlerrm,60);
      end;
      execute 'reset role';
      insert into sc(tbl,role,op,outcome,lo,hi) values (tb,rl,'create',ok,lo,(select coalesce(max(id),0) from private.state_log));
      -- each status change on a fresh draft, then an edit at that status
      for st in select jsonb_array_elements_text(cfg->'ladder') loop
        n := n + 1;
        perform set_config('request.jwt.claims','{"role":"service_role"}',true);
        vals := format('%L,%L,%L,''draft''', T, 'ZZ-CTRL-'||tb||'-'||rl||'-'||n, case cfg->>'p' when 'c' then CUST else SUP end) || case when cfg ? 'wh' then format(',%L',WH) else '' end;
        execute format('insert into public.%I(%s) values (%s) returning id', tb, cols, vals) into did;
        perform set_config('request.jwt.claims', json_build_object('sub',uid,'role','authenticated')::text, true);
        select coalesce(max(id),0) into lo from private.state_log;
        begin
          execute 'set local role authenticated';
          execute format('update public.%I set status=%L where id=%L', tb, st, did);
          get diagnostics rc = row_count; ok := case when rc=0 then 'no row visible/0 rows' else 'ok' end;
        exception when others then ok := 'ERR '||sqlstate||' '||left(sqlerrm,60);
        end;
        execute 'reset role';
        insert into sc(tbl,role,op,outcome,lo,hi) values (tb,rl,'status draft->'||st,ok,lo,(select coalesce(max(id),0) from private.state_log));
        select coalesce(max(id),0) into lo from private.state_log;
        begin
          execute 'set local role authenticated';
          execute format('update public.%I set %s where id=%L', tb, case when hasupd then 'updated_at=now()' else 'id=id' end, did);
          get diagnostics rc = row_count; ok := case when rc=0 then 'no row visible/0 rows' else 'ok' end;
        exception when others then ok := 'ERR '||sqlstate||' '||left(sqlerrm,60);
        end;
        execute 'reset role';
        insert into sc(tbl,role,op,outcome,lo,hi) values (tb,rl,'edit at '||st,ok,lo,(select coalesce(max(id),0) from private.state_log));
      end loop;
    end loop;
  end loop;
end $$;
\echo == 1. outcome per action (count) ==
select op like 'status%' as is_status, outcome, count(*) from sc group by 1,2 order by 1,3 desc;
\echo == 2. state_log inside the action windows, grouped by verdict ==
select l.verdict, count(*) from private.state_log l join sc on l.id > sc.lo and l.id <= sc.hi group by 1 order by 2 desc;
\echo == 3. rows behind every would_reject_* ==
select sc.tbl, sc.role, sc.op, sc.outcome, l.verdict, l.op as dml, l.jwt_role, l.writer, l.doc_locked, l.changed
from private.state_log l join sc on l.id > sc.lo and l.id <= sc.hi where l.verdict like 'would_reject%' order by sc.tbl, sc.role, l.id;
rollback;
