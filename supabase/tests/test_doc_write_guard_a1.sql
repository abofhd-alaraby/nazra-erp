-- test_doc_write_guard_a1.sql — package A-1, both directions, on a database built from
-- supabase/migrations (scripts/db/build-local-db.mjs).
--
-- Direction 1 (the hole closes): a member WITHOUT invoices.approve cannot change a row that is
--   already approved.
-- Direction 2 (the legitimate path survives): the same member can still edit a pending row, and
--   a member who holds invoices.approve can still change an approved row.
--
-- Run: psql -v ON_ERROR_STOP=1 -f supabase/tests/test_doc_write_guard_a1.sql
-- Everything runs in one transaction that ends in ROLLBACK; it writes nothing.

\set ON_ERROR_STOP on
\set sales  b0000000-0000-0000-0000-0000000000a1
\set acct   b0000000-0000-0000-0000-0000000000a2
\set tenant a0000000-0000-0000-0000-0000000000a1
\set fail 0

-- The approved row is a fixture, not a posting: the journal guard is a DEFERRED constraint
-- trigger (it fires at COMMIT), so replication role stays replica for the whole fixture
-- transaction and goes back to origin right after it.
SET session_replication_role = replica;

BEGIN;

-- ---- fixture ---------------------------------------------------------------
-- Re-runnable: drop the invoices a previous run left behind.
DELETE FROM public.invoices WHERE tenant_id = :'tenant';
INSERT INTO public.tenants (id, name, slug, is_active) VALUES (:'tenant', 'A1 test', 'a1-test', true) ON CONFLICT (id) DO NOTHING;
INSERT INTO auth.users (id, email) VALUES (:'sales', 'a1-sales@test.local'), (:'acct', 'a1-accountant@test.local') ON CONFLICT (id) DO NOTHING;
INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES
  (:'sales', :'tenant', 'sales', true),
  (:'acct',  :'tenant', 'accountant', true)
ON CONFLICT (user_id, tenant_id) DO UPDATE SET is_default = true;
INSERT INTO public.custom_roles (id, tenant_id, name, base_role, is_system, is_active) VALUES
  ('c0000000-0000-0000-0000-0000000000a1', :'tenant', 'a1 sales', 'sales', false, true),
  ('c0000000-0000-0000-0000-0000000000a2', :'tenant', 'a1 accountant', 'accountant', false, true) ON CONFLICT (id) DO NOTHING;
DELETE FROM public.user_roles WHERE user_id IN (:'sales', :'acct');
INSERT INTO public.user_roles (user_id, role, tenant_id, custom_role_id) VALUES
  (:'sales', 'sales', :'tenant', 'c0000000-0000-0000-0000-0000000000a1'),
  (:'acct',  'accountant', :'tenant', 'c0000000-0000-0000-0000-0000000000a2');
-- The only permission that separates the two members.
-- invoices.approve is the permission this package's guard copies from approve_invoice_posted.
-- invoices.edit_after_approval belongs to the policy that already exists
-- (invoices_lock_after_approval), so a permitted member needs both to touch an approved row.
INSERT INTO public.user_permission_items (tenant_id, user_id, item_key, allowed)
  SELECT :'tenant', :'acct', k, true
    FROM unnest(ARRAY['invoices.approve','invoices.edit_after_approval']) AS k
   WHERE NOT EXISTS (SELECT 1 FROM public.user_permission_items u
                      WHERE u.user_id = :'acct' AND u.item_key = k AND u.tenant_id = :'tenant');
-- Memberships create the profile rows; both members must be active or get_current_tenant() refuses.
INSERT INTO public.profiles (id, full_name, is_active) VALUES
  (:'sales', 'sales (no approve)', true),
  (:'acct',  'accountant (approve)', true)
ON CONFLICT (id) DO UPDATE SET is_active = true;

INSERT INTO public.customers (tenant_id, name) VALUES (:'tenant', 'A1 customer') RETURNING id AS cust \gset

INSERT INTO public.invoices (tenant_id, invoice_number, customer_id, invoice_date, due_date, status, approval_status, subtotal, total_amount)
  VALUES (:'tenant', 'A1-PEND-'||floor(random()*1000000000)::text, :'cust', current_date, current_date + 30, 'pending', 'draft', 100, 100) RETURNING id AS pending \gset
-- The approved row is created while the accountant's claims are in place: an existing trigger
-- (require_invoice_approve_permission) already refuses an approved insert without the permission.
SELECT set_config('request.jwt.claim.sub', :'acct', true);
INSERT INTO public.invoices (tenant_id, invoice_number, customer_id, invoice_date, due_date, status, approval_status, subtotal, total_amount)
  VALUES (:'tenant', 'A1-APPR-'||floor(random()*1000000000)::text, :'cust', current_date, current_date + 30, 'approved', 'approved', 100, 100) RETURNING id AS approved \gset
COMMIT;
SET session_replication_role = origin;

-- ---- direction 1: sales member, no invoices.approve, approved row -----------
BEGIN;
SELECT set_config('request.jwt.claim.sub', :'sales', false);
SET LOCAL ROLE authenticated;
UPDATE public.invoices SET notes = 'a1-touch' WHERE id = :'approved';
SELECT CASE WHEN :ROW_COUNT = 0 THEN 't' ELSE 'f' END AS d1_ok \gset
ROLLBACK;
\if :d1_ok
\else
  \echo 'FAIL direction 1: approved invoice changed without invoices.approve'
  \set fail 1
\endif

-- ---- direction 2a: same member, pending row still editable ----------------
BEGIN;
SELECT set_config('request.jwt.claim.sub', :'sales', false);
SET LOCAL ROLE authenticated;
UPDATE public.invoices SET notes = 'a1-touch' WHERE id = :'pending';
SELECT CASE WHEN :ROW_COUNT = 1 THEN 't' ELSE 'f' END AS d2a_ok \gset
ROLLBACK;
\if :d2a_ok
\else
  \echo 'FAIL direction 2a: pending invoice not editable by its editor'
  \set fail 1
\endif

-- ---- direction 2b: the permitted path still works -------------------------
BEGIN;
SELECT set_config('request.jwt.claim.sub', :'acct', false);
SET LOCAL ROLE authenticated;
UPDATE public.invoices SET notes = 'a1-touch' WHERE id = :'approved';
SELECT CASE WHEN :ROW_COUNT = 1 THEN 't' ELSE 'f' END AS d2b_ok \gset
ROLLBACK;
\if :d2b_ok
\else
  \echo 'FAIL direction 2b: invoices.approve holder could not change the approved row'
  \set fail 1
\endif

-- ---- direction 3: the gap this package actually closes --------------------
-- A pending row can be edited, but it must not become 'approved' without the permission:
-- require_invoice_approve_permission watches approval_status, not status.
-- The attempt may be refused two ways (WITH CHECK raises, USING filters), so the assertion is
-- on the row afterwards: it must still be 'pending'.
\set ON_ERROR_STOP off
BEGIN;
SELECT set_config('request.jwt.claim.sub', :'sales', false);
SET LOCAL ROLE authenticated;
UPDATE public.invoices SET status = 'approved' WHERE id = :'pending';
ROLLBACK;
\set ON_ERROR_STOP on
SELECT CASE WHEN status = 'pending' THEN 't' ELSE 'f' END AS d3_ok
  FROM public.invoices WHERE id = :'pending' \gset
\if :d3_ok
\else
  \echo 'FAIL direction 3: a pending invoice became approved without invoices.approve'
  \set fail 1
\endif

SELECT CASE WHEN :fail = 0 THEN 't' ELSE 'f' END AS all_ok \gset
\if :all_ok
  \echo 'A1_TEST_PASSED: approved row blocked without the permission; pending row editable; permitted row editable.'
\else
  \echo 'A1_TEST_FAILED'
\endif
