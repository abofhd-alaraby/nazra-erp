-- 20270102170000_doc_write_guard_a1.sql
-- Package A-1 — a client write on a document table must pass the SAME check its posting
-- function passes.
--
-- WHAT THIS CLOSES (measured, not assumed)
--   1. A client flipping `invoices.status` to 'approved' without the posting permission. The
--      existing trigger require_invoice_approve_permission watches `approval_status`, not
--      `status`, so a status-only change walks past it. Direction 3 of the test proves this
--      package refuses it (the error names doc_write_guard_update).
--   2. A client INSERTing a row that is already 'approved' without the permission.
--
-- WHAT WAS ALREADY THERE (so this package is not credited for it)
--   On the published database (2027-01-02 13:58 EET, pg_policies) the invoices UPDATE policies are:
--     invoices_update_policy               PERMISSIVE
--     Tenant users can update invoices     PERMISSIVE
--     invoices_deny_update_invoices        RESTRICTIVE
--     invoices_lock_after_approval         RESTRICTIVE   <- already blocks edits to approved rows
--     invoices_tenant_restrict_update      RESTRICTIVE
--   So edits to an APPROVED invoice were already refused without invoices.edit_after_approval.
--   This package adds a layer on top; it does not open a door that was closed.
--
--   purchase_invoices is different: it has purchase_invoices_tenant_restrict_update (RESTRICTIVE)
--   and pinv_update (PERMISSIVE) and NO state guard at all. There this package is the first guard.
--
-- WHAT IT DOES NOT CLOSE (a different mechanism, a different package)
--   Editing the MONEY COLUMNS of a pending row. RLS cannot see the old row, so a policy cannot
--   compare amounts before and after. That needs a trigger-level column guard over
--   private.writer_allowlist (the H08 bundle, still in its `observe` phase).
--
-- EVIDENCE IT RESTS ON (published database, 2027-01-02)
--   * 39 UPDATE/ALL policies for `authenticated` across the 17 money tables, 19 with no
--     permission or role condition; `authenticated` holds UPDATE/INSERT/DELETE on them.
--   * As test-sales (sales, invoices.approve = false) a direct
--     `update public.invoices set notes=... where id='85ba2342-...'` returned UPDATE_ROWS=1
--     on a draft row. That is the write path this package governs; it is NOT evidence that an
--     approved row could be written.
--   * invoices state mix: approved/approved=175, draft/draft=18, pending/draft=12,
--     pending/pending=23. Zero rows with status='approved' and approval_status='draft' today,
--     which can still happen and which this package refuses from the client side.
--   * All 19 writer functions are SECURITY DEFINER, so RLS does not bind the legitimate
--     posting path and a restrictive policy cannot cut it.
--
-- THE CONDITION IS COPIED FROM EACH POSTING FUNCTION, NOT INVENTED
--   invoices           -> approve_invoice_posted  -> check_permission_item('invoices.approve')
--   purchase_invoices  -> post_purchase_invoice   -> check_section_permission(auth.uid(),'purchase_orders','edit')
--
-- THE "NOT POSTED YET" HALF uses values the tables actually hold: invoices.status defaults to
-- 'pending' (document_status: draft/pending/approved/cancelled/completed) and approval_status
-- defaults to 'draft'; the invoice screen inserts status='pending'
-- (src/components/invoices/InvoiceFormDialog.tsx:208), so 'pending' must stay writable.
-- purchase_invoices.status defaults to 'draft' (draft/posted/paid/cancelled).
--
-- SHAPE: RESTRICTIVE policies, one per table per command. Postgres ANDs a restrictive policy
-- with the permissive ones, so no existing policy is touched and the rollback is one DROP each.
--
-- Test: supabase/tests/test_doc_write_guard_a1.sql — four directions, each in its own
-- transaction, ending in ROLLBACK. Measured green on a local build of all migrations.
--
-- NOT APPLIED TO ANY DATABASE. Review first.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. The guard: one function that returns the posting function's own condition
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.doc_post_allowed(_kind text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'private'
AS $$
  SELECT CASE _kind
           WHEN 'invoices'          THEN public.check_permission_item('invoices.approve')
           WHEN 'purchase_invoices' THEN public.check_section_permission(auth.uid(), 'purchase_orders', 'edit')
           ELSE false
         END
$$;

COMMENT ON FUNCTION private.doc_post_allowed(text) IS
  'The exact permission the posting function for this document kind checks. Used by the '
  'restrictive write-guard policies so the RLS gate and the posting gate cannot drift apart.';

REVOKE ALL ON FUNCTION private.doc_post_allowed(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.doc_post_allowed(text) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. invoices — UPDATE and INSERT
-- ---------------------------------------------------------------------------

CREATE POLICY doc_write_guard_update ON public.invoices
  AS RESTRICTIVE
  FOR UPDATE
  TO authenticated
  USING (
    (status IN ('draft', 'pending') AND coalesce(approval_status, '') <> 'approved')
    OR private.doc_post_allowed('invoices')
  )
  WITH CHECK (
    (status IN ('draft', 'pending') AND coalesce(approval_status, '') <> 'approved')
    OR private.doc_post_allowed('invoices')
  );

CREATE POLICY doc_write_guard_insert ON public.invoices
  AS RESTRICTIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (status IN ('draft', 'pending') AND coalesce(approval_status, '') <> 'approved')
    OR private.doc_post_allowed('invoices')
  );

-- ---------------------------------------------------------------------------
-- 3. purchase_invoices — UPDATE and INSERT
-- ---------------------------------------------------------------------------

CREATE POLICY doc_write_guard_update ON public.purchase_invoices
  AS RESTRICTIVE
  FOR UPDATE
  TO authenticated
  USING (
    status = 'draft'
    OR private.doc_post_allowed('purchase_invoices')
  )
  WITH CHECK (
    status = 'draft'
    OR private.doc_post_allowed('purchase_invoices')
  );

CREATE POLICY doc_write_guard_insert ON public.purchase_invoices
  AS RESTRICTIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (
    status = 'draft'
    OR private.doc_post_allowed('purchase_invoices')
  );

COMMIT;
