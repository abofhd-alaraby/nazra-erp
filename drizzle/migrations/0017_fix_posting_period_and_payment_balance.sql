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
DO $do$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('public.post_document_atomic(text,text,uuid,jsonb)'::regprocedure);
  IF position('AND status = ''open''' in d) = 0 THEN RAISE EXCEPTION 'pattern not found'; END IF;
  d := replace(d, 'AND status = ''open''', 'AND NOT is_closed');
  EXECUTE d;
END $do$;

CREATE OR REPLACE FUNCTION public.atomic_customer_balance_update(_customer_id uuid, _amount numeric, _tenant_id uuid)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE _t uuid;
BEGIN
  _t := CASE WHEN auth.uid() IS NULL THEN _tenant_id ELSE public.get_current_tenant() END;
  IF _t IS NULL THEN RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501'; END IF;
  UPDATE customers SET current_balance = COALESCE(current_balance, 0) - _amount
  WHERE id = _customer_id AND tenant_id = _t;
  IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found in current tenant' USING ERRCODE = '42501'; END IF;
END; $$;
REVOKE EXECUTE ON FUNCTION public.atomic_customer_balance_update(uuid,numeric,uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.atomic_customer_balance_update(uuid,numeric,uuid) TO service_role;