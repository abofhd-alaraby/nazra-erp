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
-- PH1A-NAZRA-001 · BND-05 — Delta D-2
-- The guard trigger referenced NEW.entity_type, a column that exists on
-- activity_logs but not on audit_trail, which broke audit_trail inserts.
-- Field access is now row-type agnostic.
CREATE OR REPLACE FUNCTION public.ph1a_fill_log_tenant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  j jsonb := to_jsonb(NEW);
BEGIN
  IF NEW.tenant_id IS NULL THEN
    NEW.tenant_id := public.get_current_tenant();
  END IF;

  IF NEW.tenant_id IS NULL AND (j->>'entity_type') = 'tenants' THEN
    BEGIN
      NEW.tenant_id := (j->>'entity_id')::uuid;
    EXCEPTION WHEN others THEN
      NEW.tenant_id := NULL;
    END;
  END IF;

  IF NEW.tenant_id IS NULL THEN
    RETURN NULL;  -- platform-plane event: skip logging, never block the write
  END IF;

  RETURN NEW;
END;
$$;
