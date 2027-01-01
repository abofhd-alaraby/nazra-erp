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
CREATE OR REPLACE FUNCTION public.batch_validate_delete(p_ids uuid[])
RETURNS TABLE(customer_id uuid, customer_name text, open_invoice_count bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  _user_id uuid := auth.uid();
  _tenant_id uuid := public.get_current_tenant();
BEGIN
  IF _user_id IS NULL OR _tenant_id IS NULL THEN
    RAISE EXCEPTION 'Authentication and company membership required' USING ERRCODE = '42501';
  END IF;
  IF NOT public.check_section_permission(_user_id, 'customers', 'delete') THEN
    RAISE EXCEPTION 'Customer deletion permission required' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
    SELECT c.id, c.name, COUNT(i.id)
    FROM public.customers c
    JOIN public.invoices i ON i.customer_id = c.id AND i.tenant_id = _tenant_id
    WHERE c.id = ANY(p_ids)
      AND c.tenant_id = _tenant_id
      AND i.payment_status IN ('pending', 'partial')
    GROUP BY c.id, c.name
    HAVING COUNT(i.id) > 0;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.batch_validate_delete(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.batch_validate_delete(uuid[]) TO authenticated, service_role;