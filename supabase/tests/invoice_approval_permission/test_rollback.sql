\set ON_ERROR_STOP on
-- Rollback acceptance: the rollback must restore the 20261206115000 guard body (the one that blocks
-- self-approval), the UPDATE-only trigger, the role gate, and remove the grants this migration added.
-- Run after applying the rollback, with run.sh.

select set_config('request.jwt.claims','{"sub":"22222222-2222-2222-2222-222222222222"}',false);
select set_config('test.tenant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',false);

-- grant removed by the rollback
do $$ begin
  if exists (select 1 from public.role_permission_items where item_key = 'invoices.approve') then
    raise exception 'FAIL: grants survived the rollback';
  end if;
  raise notice 'PASS R1: grants removed';
end $$;

-- trigger back to UPDATE only
do $$ begin
  if exists (select 1 from pg_trigger where tgname = 'trg_guard_invoice_self_approval'
              and tgtype & 4 = 4) then
    raise exception 'FAIL: trigger still fires on INSERT';
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_guard_invoice_self_approval') then
    raise exception 'FAIL: trigger missing';
  end if;
  raise notice 'PASS R2: trigger exists and no longer fires on INSERT';
end $$;

-- self-approval blocked again
insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount)
values ('eeeeeeee-0000-0000-0000-000000000001','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-RB-1','22222222-2222-2222-2222-222222222222','pending','draft',10);
do $$ begin
  begin
    perform public.approve_invoice_posted('eeeeeeee-0000-0000-0000-000000000001');
    raise exception 'FAIL: rollback did not restore the self-approval block';
  exception when insufficient_privilege then
    if sqlerrm not like 'SELF_APPROVAL%' then raise exception 'FAIL: wrong error %', sqlerrm; end if;
    raise notice 'PASS R3: SELF_APPROVAL block restored (%)', sqlerrm;
  end;
end $$;

-- the independent item is gone: a per-user grant no longer opens the gate
insert into public.user_permission_items (tenant_id, user_id, item_key, allowed)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333','invoices.approve',true);
insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount)
values ('eeeeeeee-0000-0000-0000-000000000002','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-RB-2','22222222-2222-2222-2222-222222222222','pending','draft',10);
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
do $$ begin
  begin
    perform public.approve_invoice_posted('eeeeeeee-0000-0000-0000-000000000002');
    raise exception 'FAIL: item grant still opened the gate after rollback';
  exception when insufficient_privilege then
    raise notice 'PASS R4: role gate restored (%)', sqlerrm;
  end;
end $$;

-- accountant still passes through the role gate after rollback (invoice created by sales)
insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount)
values ('eeeeeeee-0000-0000-0000-000000000003','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-RB-3','33333333-3333-3333-3333-333333333333','pending','draft',10);
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
do $$ declare v jsonb; begin
  v := public.approve_invoice_posted('eeeeeeee-0000-0000-0000-000000000003');
  if v->>'new_status' <> 'approved' then raise exception 'FAIL: %', v; end if;
  raise notice 'PASS R5: accountant still approves through the restored role gate';
end $$;
