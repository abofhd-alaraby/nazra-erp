-- Posting smoke test. Run after EVERY migration, on the test tenant, inside a transaction that is rolled back.
-- Expected: one journal is created, is_posted=true, debit = credit, the invoice becomes frozen. Any error = stop.
-- Uses only ZZ-CTRL data; leaves nothing behind (ROLLBACK).
begin;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
select left(public.post_document_atomic(
  'ZZ-CTRL-SMOKE','invoice','3d1f43d3-f9c8-4630-98cf-008f47e6f924'::uuid,
  jsonb_build_object('tenant_id','a0000000-0000-0000-0000-000000000001','description','ZZ-CTRL-SMOKE',
    'lines', jsonb_build_array(
      jsonb_build_object('account_code','1130','side','debit','amount',250),
      jsonb_build_object('account_code','4000','side','credit','amount',250))))::text, 8) as journal_id;
reset role;
select is_posted, total_debit, total_credit from journals where description='ZZ-CTRL-SMOKE';          -- t | 250 | 250
select private.has_posted_journal('invoice','3d1f43d3-f9c8-4630-98cf-008f47e6f924') as invoice_frozen;  -- t
rollback;
select count(*) as leftover_after_rollback from journals where description='ZZ-CTRL-SMOKE';              -- 0
-- Also confirm a signed-in user without rights cannot call it (expect 42501):
--   set local role authenticated + jwt sub of the sales user, then call post_document_atomic.
