\set ON_ERROR_STOP on
-- Acceptance tests for 20261207200000_invoice_approval_permission_and_self_approval_log.sql
-- Decision: /memory/knowledge/decisions/nazra-document-rules.md
--   * approval is its own per-user permission (default admin + accountant; sales/storekeeper/hr/viewer closed)
--   * self-approval is allowed and must show in the activity log
-- Run with run.sh, never against a real database.

-- ============ assertions ============
do $$ begin
  if (select count(*) from public.role_permission_items where item_key = 'invoices.approve') <> 2 then
    raise exception 'FAIL: seed rows = % (expected 2)', (select count(*) from public.role_permission_items where item_key='invoices.approve');
  end if;
  if exists (select 1 from public.role_permission_items where role_id = 'cccccccc-0000-0000-0000-000000000002') then
    raise exception 'FAIL: sales role got a grant';
  end if;
  if exists (select 1 from public.role_permission_items where role_id = 'cccccccc-0000-0000-0000-000000000004') then
    raise exception 'FAIL: mixed role (accountant+viewer, base_role null) got a grant';
  end if;
  if not exists (select 1 from public.role_permission_items where role_id = 'cccccccc-0000-0000-0000-000000000003' and allowed) then
    raise exception 'FAIL: accountant-only custom role with null base_role got no grant';
  end if;
  raise notice 'PASS 1: grants = 2 (accountant base_role + accountant-only custom role); sales and mixed role not granted';
end $$;

-- invoices under test
insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount) values
 ('dddddddd-0000-0000-0000-000000000001','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-OWN-ACC','22222222-2222-2222-2222-222222222222','pending','draft',1000),
 ('dddddddd-0000-0000-0000-000000000002','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-SALES-1','33333333-3333-3333-3333-333333333333','pending','draft',2000),
 ('dddddddd-0000-0000-0000-000000000003','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-ADMIN','33333333-3333-3333-3333-333333333333','pending','draft',3000),
 ('dddddddd-0000-0000-0000-000000000004','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-GRANTED','33333333-3333-3333-3333-333333333333','pending','draft',4000),
 ('dddddddd-0000-0000-0000-000000000005','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-REVOKED','33333333-3333-3333-3333-333333333333','pending','draft',5000);

-- ============ 2: accountant approves an invoice created by someone else: no self-approval row ============
select set_config('request.jwt.claims','{"sub":"22222222-2222-2222-2222-222222222222"}',false);
select set_config('test.tenant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',false);
do $$ declare v jsonb; n int; begin
  v := public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000002');
  if v->>'new_status' <> 'approved' then raise exception 'FAIL: %', v; end if;
  select count(*) into n from public.activity_logs where entity_id = 'dddddddd-0000-0000-0000-000000000002';
  if n <> 0 then raise exception 'FAIL: % activity rows on a normal approval', n; end if;
  raise notice 'PASS 2: accountant approves a sales invoice (no self-approval row)';
end $$;

-- ============ 3: self-approval allowed AND logged ============
do $$ declare v jsonb; r public.activity_logs; begin
  v := public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000001');
  if v->>'new_status' <> 'approved' then raise exception 'FAIL self-approval blocked: %', v; end if;
  select * into r from public.activity_logs where entity_id = 'dddddddd-0000-0000-0000-000000000001';
  if r.id is null then raise exception 'FAIL: self-approval not logged'; end if;
  if r.action <> 'self_approval' then raise exception 'FAIL action=%', r.action; end if;
  if r.entity_type <> 'invoice' then raise exception 'FAIL entity_type=%', r.entity_type; end if;
  if r.entity_name <> 'INV-OWN-ACC' then raise exception 'FAIL entity_name=%', r.entity_name; end if;
  if r.user_id <> '22222222-2222-2222-2222-222222222222' then raise exception 'FAIL user_id=%', r.user_id; end if;
  if (r.new_values->>'approved_by_name') <> 'المحاسب' then raise exception 'FAIL name=%', r.new_values->>'approved_by_name'; end if;
  if (r.new_values->>'at_creation') <> 'false' then raise exception 'FAIL at_creation=%', r.new_values->>'at_creation'; end if;
  if (r.old_values->>'approval_status') <> 'draft' then raise exception 'FAIL old=%', r.old_values; end if;
  raise notice 'PASS 3: self-approval allowed, logged (action/entity/name/at_creation)';
end $$;

-- ============ 4: sales (no grant) refused ============
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
do $$ begin
  begin
    perform public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000003');
    raise exception 'FAIL: sales approved without the item';
  exception when insufficient_privilege then
    if sqlerrm not like 'PERMISSION_DENIED%' then raise exception 'FAIL: wrong error %', sqlerrm; end if;
    raise notice 'PASS 4: sales refused (%)', sqlerrm;
  end;
end $$;

-- ============ 5: admin passes without any grant row ============
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
do $$ declare v jsonb; begin
  v := public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000003');
  if v->>'new_status' <> 'approved' then raise exception 'FAIL admin: %', v; end if;
  raise notice 'PASS 5: admin approves';
end $$;

-- ============ 6: the permission is addable per user (user_permission_items) ============
insert into public.user_permission_items (tenant_id, user_id, item_key, allowed)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333','invoices.approve',true);
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
do $$ declare v jsonb; begin
  v := public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000004');
  if v->>'new_status' <> 'approved' then raise exception 'FAIL granted: %', v; end if;
  raise notice 'PASS 6: per-user grant lets sales approve';
end $$;

-- ============ 7: and removable per user (override false beats the role grant) ============
insert into public.user_permission_items (tenant_id, user_id, item_key, allowed)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222','invoices.approve',false);
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
do $$ begin
  begin
    perform public.approve_invoice_posted('dddddddd-0000-0000-0000-000000000005');
    raise exception 'FAIL: revoked accountant still approved';
  exception when insufficient_privilege then
    raise notice 'PASS 7: per-user revoke blocks the accountant';
  end;
end $$;
delete from public.user_permission_items where user_id = '22222222-2222-2222-2222-222222222222' and item_key='invoices.approve';
delete from public.user_permission_items where user_id = '33333333-3333-3333-3333-333333333333' and item_key='invoices.approve';

-- ============ 8: INSERT path — an approved invoice that never sees an UPDATE is still logged ============
select set_config('request.jwt.claim.sub','55555555-5555-5555-5555-555555555555',false);
do $$ declare r public.activity_logs; inv public.invoices; begin
  insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount)
  values ('dddddddd-0000-0000-0000-000000000009','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-INSERT-APPROVED','55555555-5555-5555-5555-555555555555','pending','approved',900)
  returning * into inv;
  if inv.approved_by is null then raise exception 'FAIL: insert-approved has no approved_by'; end if;
  if inv.approved_at is null then raise exception 'FAIL: insert-approved has no approved_at'; end if;
  select * into r from public.activity_logs where entity_id = 'dddddddd-0000-0000-0000-000000000009';
  if r.id is null then raise exception 'FAIL: insert-approved not logged'; end if;
  if (r.new_values->>'at_creation') <> 'true' then raise exception 'FAIL at_creation=%', r.new_values->>'at_creation'; end if;
  raise notice 'PASS 8: INSERT-approved logged, approved_by/at stamped';
end $$;

-- ============ 9: metadata lock still holds ============
do $$ begin
  begin
    update public.invoices set approved_by = '11111111-1111-1111-1111-111111111111'
     where id = 'dddddddd-0000-0000-0000-000000000009';
    raise exception 'FAIL: metadata change without status change was allowed';
  exception when insufficient_privilege then
    if sqlerrm not like 'APPROVAL_META_LOCKED%' then raise exception 'FAIL: wrong error %', sqlerrm; end if;
    raise notice 'PASS 9: APPROVAL_META_LOCKED still raised';
  end;
end $$;

-- ============ 10: leaving approved clears the metadata ============
do $$ declare inv public.invoices; begin
  update public.invoices set approval_status = 'rejected', rejection_reason = 'x'
   where id = 'dddddddd-0000-0000-0000-000000000009' returning * into inv;
  if inv.approved_by is not null or inv.approved_at is not null then
    raise exception 'FAIL: metadata not cleared (%/%)', inv.approved_by, inv.approved_at;
  end if;
  raise notice 'PASS 10: leaving approved clears approved_by/approved_at';
end $$;

-- ============ 11: service context (no auth.uid()) keeps working, no self-approval row ============
select set_config('request.jwt.claims','{}',false);
do $$ declare inv public.invoices; n int; begin
  insert into public.invoices (id, tenant_id, invoice_number, created_by, status, approval_status, total_amount)
  values ('dddddddd-0000-0000-0000-000000000010','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','INV-SERVICE','22222222-2222-2222-2222-222222222222','pending','approved',100)
  returning * into inv;
  if inv.approved_at is null or inv.approval_source is null then raise exception 'FAIL: service path not defaulted'; end if;
  select count(*) into n from public.activity_logs where entity_id = 'dddddddd-0000-0000-0000-000000000010';
  if n <> 0 then raise exception 'FAIL: service-path approval logged as self-approval'; end if;
  raise notice 'PASS 11: service path (auth.uid() null) still works and logs nothing';
end $$;

-- ============ 12: the anon key cannot execute the approval function (FIX-051 guard) ============
do $$ begin
  if has_function_privilege('anon', 'public.approve_invoice_posted(uuid)', 'execute') then
    raise exception 'FAIL: anon can execute approve_invoice_posted';
  end if;
  if not has_function_privilege('authenticated', 'public.approve_invoice_posted(uuid)', 'execute') then
    raise exception 'FAIL: authenticated cannot execute approve_invoice_posted';
  end if;
  raise notice 'PASS 12: anon cannot execute approve_invoice_posted, authenticated can';
end $$;
