-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.  |  سجل تاريخي فقط — لا يُشغَّل.
--
-- Frozen 2026-12-26. This is the second migration path in the repository (drizzle-kit,
-- 22 files, last touched 2026-11-29). It was applied by hand to the published database
-- (see docs/governance/) but it is NOT part of a clean build: supabase/migrations is the
-- only source of schema from now on.
--
-- Measured 2026-12-26 on a clean build of the 280 supabase migrations:
--   * guard_period_reopening, guard_journal_dimension_tenant, prevent_tenant_reassignment,
--     guard_employee_self_salary, guard_customer_credit_limit, restore_reference_contract,
--     restore_table_contract  — not created by any migration (repo-side gap)
--   * atomic_customer_balance_update / atomic_supplier_balance_update — deliberately dropped
--     by 20261205190000 / 20261205200000, so their absence is correct
--
-- Nothing here is converted into a migration yet: the published database has to be read first
-- so that each object is classified as either a template gap or a new decision.
-- See docs/governance/DRIZZLE_FROZEN.md.
-- ===================================================================================
-- FIN-OBS-001 remediation (authorized): reconcile paid_amount/payment_status
-- for the three named invoices whose recorded payments were not reflected.
-- Data-only. No ledger posting, no payment mutation, no journal changes.
DO $$
DECLARE
  v_ids uuid[] := ARRAY[
    'e1000001-0000-0000-0000-000000000006',
    'e1000001-0000-0000-0000-000000000008',
    'e1000001-0000-0000-0000-000000000013'
  ]::uuid[];
BEGIN
  UPDATE public.invoices i
  SET paid_amount = s.paid,
      payment_status = CASE
        WHEN s.paid <= 0 THEN 'pending'::payment_status
        WHEN s.paid >= i.total_amount THEN 'paid'::payment_status
        ELSE 'partial'::payment_status
      END,
      updated_at = now()
  FROM (
    SELECT p.invoice_id, ROUND(COALESCE(SUM(p.amount),0) * 100) / 100 AS paid
    FROM public.payments p
    WHERE p.invoice_id = ANY(v_ids)
    GROUP BY p.invoice_id
  ) s
  WHERE i.id = s.invoice_id
    AND i.id = ANY(v_ids)
    AND COALESCE(i.paid_amount, 0) <> s.paid;
END $$;