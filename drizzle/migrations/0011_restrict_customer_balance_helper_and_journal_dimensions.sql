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
REVOKE EXECUTE ON FUNCTION public.atomic_customer_balance_update(uuid,numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.atomic_customer_balance_update(uuid,numeric) TO service_role;
CREATE OR REPLACE FUNCTION public.guard_journal_dimension_tenant() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE journal_tenant uuid;
BEGIN
 SELECT tenant_id INTO journal_tenant FROM public.journals WHERE id = NEW.journal_id;
 IF journal_tenant IS NULL OR NEW.tenant_id IS DISTINCT FROM journal_tenant THEN
  RAISE EXCEPTION 'Invalid journal tenant' USING ERRCODE='42501';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.chart_of_accounts WHERE id=NEW.account_id AND tenant_id=journal_tenant)
 OR (NEW.cost_center_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tenant_cost_centers WHERE id=NEW.cost_center_id AND tenant_id=journal_tenant))
 OR (NEW.project_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tenant_projects WHERE id=NEW.project_id AND tenant_id=journal_tenant))
 OR (NEW.department_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tenant_departments WHERE id=NEW.department_id AND tenant_id=journal_tenant)) THEN
  RAISE EXCEPTION 'Journal reference must belong to its tenant' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END; $$;
REVOKE ALL ON FUNCTION public.guard_journal_dimension_tenant() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zz_guard_journal_dimension_tenant BEFORE INSERT OR UPDATE OF journal_id, tenant_id, account_id, cost_center_id, project_id, department_id ON public.journal_entries FOR EACH ROW EXECUTE FUNCTION public.guard_journal_dimension_tenant();