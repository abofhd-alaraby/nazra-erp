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
CREATE OR REPLACE FUNCTION public.get_current_tenant()
 RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
    SELECT ut.tenant_id
    FROM public.user_tenants ut
    WHERE ut.user_id = auth.uid()
      AND ut.is_default = true
      AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = ut.user_id AND p.is_active = false)
    LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.find_duplicate_customers(p_tenant_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id1 uuid, name1 text, phone1 text, id2 uuid, name2 text, phone2 text, similarity_score double precision, match_type text)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $function$
DECLARE _tenant uuid;
BEGIN
  _tenant := public.get_current_tenant();
  IF _tenant IS NULL THEN RETURN; END IF;
  IF p_tenant_id IS NOT NULL AND p_tenant_id IS DISTINCT FROM _tenant THEN
    RAISE EXCEPTION 'cross-tenant access denied' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT * FROM (
    SELECT a.id, a.name, a.phone, b.id, b.name, b.phone,
      similarity(a.name, b.name)::float AS sim, 'name'::text
    FROM public.customers a JOIN public.customers b ON a.id < b.id
    WHERE a.tenant_id = _tenant AND b.tenant_id = _tenant AND similarity(a.name, b.name) > 0.5
    UNION ALL
    SELECT a.id, a.name, a.phone, b.id, b.name, b.phone, 1.0::float, 'phone'::text
    FROM public.customers a JOIN public.customers b ON a.id < b.id
    WHERE a.tenant_id = _tenant AND b.tenant_id = _tenant
      AND a.phone IS NOT NULL AND a.phone != '' AND a.phone = b.phone
      AND similarity(a.name, b.name) <= 0.5
  ) sub
  ORDER BY sub.sim DESC
  LIMIT 50;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE _result jsonb; _tenant uuid;
BEGIN
  _tenant := public.get_current_tenant();
  IF _tenant IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.customers c WHERE c.id = _customer_id AND c.tenant_id = _tenant
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object('amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0), 'count', COUNT(*) FILTER (WHERE days <= 30)),
    'bucket_31_60', jsonb_build_object('amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0), 'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60)),
    'bucket_61_90', jsonb_build_object('amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0), 'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90)),
    'bucket_90_plus', jsonb_build_object('amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0), 'count', COUNT(*) FILTER (WHERE days > 90)),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*)
  ) INTO _result
  FROM (
    SELECT EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp)))::integer AS days,
      (i.total_amount - COALESCE(i.paid_amount, 0)) AS outstanding
    FROM invoices i
    WHERE i.customer_id = _customer_id AND i.tenant_id = _tenant
      AND i.payment_status IN ('pending', 'partial')
  ) sub;
  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_customer_credit_limit()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NEW.credit_limit IS DISTINCT FROM OLD.credit_limit
     AND COALESCE(NEW.credit_limit, 0) > COALESCE(OLD.credit_limit, 0)
     AND NOT public.check_financial_limit(auth.uid(), 'credit', COALESCE(NEW.credit_limit, 0)) THEN
    RAISE EXCEPTION 'credit limit exceeds your allowed financial limit' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.guard_customer_credit_limit() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS trg_guard_customer_credit_limit ON public.customers;
CREATE TRIGGER trg_guard_customer_credit_limit
  BEFORE UPDATE OF credit_limit ON public.customers
  FOR EACH ROW EXECUTE FUNCTION public.guard_customer_credit_limit();