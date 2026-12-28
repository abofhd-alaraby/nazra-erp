-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 58da6beb6cc53db009e4324834b4a2d9d72837f4a705130e02cd971b568d75b4

-- 20261228230000_l20_qualify_table_refs.sql
-- Hardening bundle 1: qualify table references in 20 SECURITY DEFINER functions
-- that are callable from /rpc/, reachable by authenticated, and read a table by
-- an unqualified name. Generated from main@882e9c5e, not from a snapshot.
--
-- Every function carries a baseline guard: the body is replaced only if md5(prosrc)
-- is exactly what this bundle was generated against. A mismatch raises and stops.
--
-- merge_customers_atomic is deliberately NOT here: its owner bundle (pkg-merge-
-- customers-fix) holds a newer body with FOR NO KEY UPDATE and ORDER BY c.id.
--
-- search_path stays 'public' on purpose: with every table reference qualified the
-- relation path is closed, and changing search_path is a separate decision.

-- get_customer_financial_summary : 0 refs qualified | baseline md5(prosrc)=57a0c89e5c3b109fb63ff6f2dc4c84ff
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_customer_financial_summary'
         and pg_get_function_identity_arguments(p.oid) = '_customer_id uuid') is distinct from '57a0c89e5c3b109fb63ff6f2dc4c84ff' then
    raise exception 'BASELINE_MISMATCH: get_customer_financial_summary changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_customer_financial_summary(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_financial_summary(_customer_id);
END; $function$;

-- get_supplier_financial_summary : 6 refs qualified | baseline md5(prosrc)=676b1ec4daacfdf0ffba7f9d81cb8b32
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_supplier_financial_summary'
         and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid') is distinct from '676b1ec4daacfdf0ffba7f9d81cb8b32' then
    raise exception 'BASELINE_MISMATCH: get_supplier_financial_summary changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _order_count integer;
  _pending_order_count integer;
  _last_order_date timestamptz;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases from purchase orders
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _order_count
  FROM public.purchase_orders WHERE supplier_id = _supplier_id;

  -- Pending order count
  SELECT COUNT(*)
  INTO _pending_order_count
  FROM public.purchase_orders WHERE supplier_id = _supplier_id AND status IN ('pending', 'draft');

  -- Last order date
  SELECT MAX(created_at)
  INTO _last_order_date
  FROM public.purchase_orders WHERE supplier_id = _supplier_id;

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM public.supplier_payments WHERE supplier_id = _supplier_id;

  -- DSO: Average days between order date and payment date
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      sp.payment_date::timestamp - po.created_at::timestamp
    )) / 86400)
  ))
  INTO _dso
  FROM public.supplier_payments sp
  JOIN public.purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'order_count', _order_count,
    'pending_order_count', _pending_order_count,
    'last_order_date', _last_order_date,
    'avg_order_value', CASE WHEN _order_count > 0 THEN ROUND((_total_purchases / _order_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso
  ) INTO _result;

  RETURN _result;
END;
$function$;

-- get_dashboard_overview : 19 refs qualified | baseline md5(prosrc)=e26eeb1269cc365311e0340b1805379a
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_dashboard_overview'
         and pg_get_function_identity_arguments(p.oid) = '') is distinct from 'e26eeb1269cc365311e0340b1805379a' then
    raise exception 'BASELINE_MISMATCH: get_dashboard_overview changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_customers bigint;
  v_products bigint;
  v_invoices bigint;
  v_quotations bigint;
  v_current_period bigint;
  v_previous_period bigint;
  v_monthly jsonb;
  v_today_revenue numeric;
  v_mtd_revenue numeric;
  v_outstanding_ar numeric;
  v_overdue_ar numeric;
  v_cash_balance numeric;
  v_pending_approvals bigint;
  v_dso numeric;
  v_credit_sales_90 numeric;
  v_gross_margin_value numeric;
  v_gross_margin_pct numeric;
  v_thirty timestamptz := now() - interval '30 days';
  v_sixty timestamptz := now() - interval '60 days';
  v_ninety timestamptz := now() - interval '90 days';
  v_six_months_start timestamptz := date_trunc('month', now() - interval '5 months');
  v_today_start timestamptz := date_trunc('day', now());
  v_month_start timestamptz := date_trunc('month', now());
BEGIN
  v_tenant := public.get_user_tenant_id(auth.uid());
  IF v_tenant IS NULL THEN
    RETURN jsonb_build_object('error', 'no_tenant');
  END IF;

  -- H15/6.4: quotations_count في الـMV جاي من الجدول الميت (صفر)، فمش بناخده منه أبدًا.
  -- الباقي بنقراه من الـMV لو مُعبّأ، وإلا من الجداول الحقيقية.
  IF (SELECT relispopulated FROM pg_class WHERE oid = 'public.mv_dashboard_counts'::regclass) THEN
    SELECT customers_count, products_count, invoices_count
      INTO v_customers, v_products, v_invoices
    FROM public.mv_dashboard_counts WHERE tenant_id = v_tenant;
  END IF;
  SELECT COUNT(*) INTO v_quotations FROM public.quotes WHERE tenant_id = v_tenant;

  IF v_customers IS NULL THEN
    SELECT COUNT(*) INTO v_customers FROM public.customers WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_products  FROM public.products  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_invoices  FROM public.invoices  WHERE tenant_id = v_tenant;
    -- H15/6.4: quotations جدول ميت — المصدر quotes
    SELECT COUNT(*) INTO v_quotations FROM public.quotes WHERE tenant_id = v_tenant;
  END IF;

  SELECT COUNT(*) INTO v_current_period FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_thirty;
  SELECT COUNT(*) INTO v_previous_period FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_sixty AND created_at < v_thirty;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('month', to_char(month_start, 'YYYY-MM'), 'sales', total_sales) ORDER BY month_start), '[]'::jsonb)
  INTO v_monthly
  FROM (
    SELECT date_trunc('month', created_at) AS month_start, COALESCE(SUM(total_amount), 0)::numeric AS total_sales
    FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_six_months_start AND public.is_approved_invoice(status, approval_status)
    GROUP BY date_trunc('month', created_at)
  ) m;

  SELECT COALESCE(SUM(total_amount), 0) INTO v_today_revenue FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_today_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(total_amount), 0) INTO v_mtd_revenue FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_month_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_outstanding_ar
  FROM public.invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_overdue_ar
  FROM public.invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND due_date IS NOT NULL AND due_date < CURRENT_DATE AND public.is_approved_invoice(status, approval_status);
  -- Cash balance comes from the ledger (cash 1110 + banks 1120), which every
  -- payment and receipt already posts to. cash_registers stays as a fallback
  -- for tenants that keep registers instead of ledger postings.
  SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
  FROM public.chart_of_accounts WHERE tenant_id = v_tenant AND code IN ('1110', '1120');
  IF v_cash_balance = 0 THEN
    SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
    FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active = true;
  END IF;
  SELECT COUNT(*) INTO v_pending_approvals FROM public.invoices WHERE tenant_id = v_tenant AND approval_status = 'pending';
  SELECT COALESCE(SUM(total_amount), 0) INTO v_credit_sales_90 FROM public.invoices WHERE tenant_id = v_tenant AND created_at >= v_ninety AND public.is_approved_invoice(status, approval_status);

  v_dso := CASE WHEN v_credit_sales_90 > 0 THEN ROUND((v_outstanding_ar / v_credit_sales_90 * 90)::numeric, 1) ELSE 0 END;

  SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0) INTO v_gross_margin_value
  FROM public.invoice_items ii
  JOIN public.invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN public.products p ON p.id = ii.product_id
  WHERE inv.tenant_id = v_tenant AND inv.created_at >= v_month_start AND public.is_approved_invoice(inv.status, inv.approval_status);

  v_gross_margin_pct := CASE WHEN v_mtd_revenue > 0 THEN ROUND((v_gross_margin_value / v_mtd_revenue * 100)::numeric, 1) ELSE 0 END;

  RETURN jsonb_build_object(
    'customers_count', v_customers, 'products_count', v_products,
    'invoices_count', v_invoices, 'quotations_count', v_quotations,
    'current_period_invoices', v_current_period, 'previous_period_invoices', v_previous_period,
    'monthly_sales', v_monthly, 'today_revenue', v_today_revenue, 'mtd_revenue', v_mtd_revenue,
    'outstanding_ar', v_outstanding_ar, 'overdue_ar', v_overdue_ar,
    'cash_balance', v_cash_balance, 'pending_approvals', v_pending_approvals,
    'dso_days', v_dso, 'gross_margin_value', ROUND(v_gross_margin_value::numeric, 2),
    'gross_margin_pct', v_gross_margin_pct
  );
END;
$function$;

-- get_permission_matrix : 2 refs qualified | baseline md5(prosrc)=fad04c26dbd878de2dd30d2cfc9f44bf
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_permission_matrix'
         and pg_get_function_identity_arguments(p.oid) = '_user_id uuid') is distinct from 'fad04c26dbd878de2dd30d2cfc9f44bf' then
    raise exception 'BASELINE_MISMATCH: get_permission_matrix changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_permission_matrix(_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cached JSONB;
  _tenant UUID;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  _tenant := get_current_tenant();
  
  SELECT matrix INTO _cached
  FROM public.permission_matrix_cache
  WHERE user_id = _user_id AND tenant_id = _tenant AND expires_at > now()
  LIMIT 1;
  
  IF _cached IS NOT NULL THEN RETURN _cached; END IF;
  
  _cached := compute_permission_matrix(_user_id);
  
  INSERT INTO public.permission_matrix_cache (user_id, tenant_id, matrix, computed_at, expires_at)
  VALUES (_user_id, _tenant, _cached, now(), now() + interval '1 hour')
  ON CONFLICT (user_id, tenant_id) DO UPDATE
  SET matrix = EXCLUDED.matrix, computed_at = EXCLUDED.computed_at, expires_at = EXCLUDED.expires_at;
  
  RETURN _cached;
END;
$function$;

-- compute_permission_matrix : 2 refs qualified | baseline md5(prosrc)=ccf1310456f7744ddebfff3adf214150
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'compute_permission_matrix'
         and pg_get_function_identity_arguments(p.oid) = '_user_id uuid') is distinct from 'ccf1310456f7744ddebfff3adf214150' then
    raise exception 'BASELINE_MISMATCH: compute_permission_matrix changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.compute_permission_matrix(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _is_admin BOOLEAN;
  _custom_role_id UUID;
  _matrix JSONB := '{}'::jsonb;
BEGIN
  -- a user's matrix is his own business, or an admin's
  IF auth.uid() IS NOT NULL
     AND auth.uid() IS DISTINCT FROM _user_id
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  _is_admin := has_role(_user_id, 'admin');
  IF _is_admin THEN
    RETURN jsonb_build_object('is_admin', true, 'sections', '*'::jsonb);
  END IF;

  SELECT custom_role_id INTO _custom_role_id FROM public.user_roles WHERE user_id = _user_id LIMIT 1;
  IF _custom_role_id IS NULL THEN
    RETURN jsonb_build_object('is_admin', false, 'sections', '{}'::jsonb);
  END IF;

  SELECT jsonb_object_agg(
    section,
    jsonb_build_object(
      'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete
    )
  ) INTO _matrix
  FROM public.role_section_permissions
  WHERE role_id = _custom_role_id;

  RETURN jsonb_build_object('is_admin', false, 'sections', COALESCE(_matrix, '{}'::jsonb));
END $function$;

-- batch_validate_delete : 2 refs qualified | baseline md5(prosrc)=7e5594fbe374e9fb2329be2c98241060
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'batch_validate_delete'
         and pg_get_function_identity_arguments(p.oid) = 'p_ids uuid[]') is distinct from '7e5594fbe374e9fb2329be2c98241060' then
    raise exception 'BASELINE_MISMATCH: batch_validate_delete changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.batch_validate_delete(p_ids uuid[])
 RETURNS TABLE(customer_id uuid, customer_name text, open_invoice_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT c.id, c.name, COUNT(i.id)
  FROM unnest(p_ids) AS cid(id)
  JOIN public.customers c ON c.id = cid.id
  JOIN public.invoices i ON i.customer_id = c.id AND i.payment_status IN ('pending', 'partial')
  WHERE c.tenant_id = public.get_current_tenant()
  GROUP BY c.id, c.name
  HAVING COUNT(i.id) > 0;
$function$;

-- find_duplicate_customers : 4 refs qualified | baseline md5(prosrc)=5c23f1f2c6932ac6ebbb69b65504178b
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'find_duplicate_customers'
         and pg_get_function_identity_arguments(p.oid) = 'p_tenant_id uuid') is distinct from '5c23f1f2c6932ac6ebbb69b65504178b' then
    raise exception 'BASELINE_MISMATCH: find_duplicate_customers changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.find_duplicate_customers(p_tenant_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id1 uuid, name1 text, phone1 text, id2 uuid, name2 text, phone2 text, similarity_score double precision, match_type text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare _t uuid;
begin
  if auth.uid() is not null then
    _t := public.get_current_tenant();
    if _t is null or not public.check_section_permission(auth.uid(),'customers','view') then
      raise exception 'PERMISSION_DENIED' using errcode='42501';
    end if;
  else
    _t := p_tenant_id;
  end if;
  return query
  select * from (
    select a.id as id1, a.name as name1, a.phone as phone1, b.id as id2, b.name as name2, b.phone as phone2,
           extensions.similarity(a.name, b.name)::float as sim, 'name'::text as mtype
    from public.customers a join public.customers b on a.id < b.id
    where (_t is null or (a.tenant_id = _t and b.tenant_id = _t))
      and extensions.similarity(a.name, b.name) > 0.5
    union all
    select a.id, a.name, a.phone, b.id, b.name, b.phone, 1.0::float, 'phone'::text
    from public.customers a join public.customers b on a.id < b.id
    where (_t is null or (a.tenant_id = _t and b.tenant_id = _t))
      and a.phone is not null and a.phone != '' and a.phone = b.phone
      and extensions.similarity(a.name, b.name) <= 0.5
  ) sub order by sub.sim desc limit 50;
end;
$function$;

-- check_sod_violation : 2 refs qualified | baseline md5(prosrc)=8947d6d56dd554b1a77afb977d825c3b
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'check_sod_violation'
         and pg_get_function_identity_arguments(p.oid) = '_user_id uuid, _section text, _action text, _entity_id uuid') is distinct from '8947d6d56dd554b1a77afb977d825c3b' then
    raise exception 'BASELINE_MISMATCH: check_sod_violation changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    _violation RECORD;
    _tenant_id UUID;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
    _tenant_id := get_current_tenant();
    
    FOR _violation IN
        SELECT sr.* FROM public.sod_rules sr
        WHERE sr.is_active = true
        AND (sr.tenant_id = _tenant_id OR sr.tenant_id IS NULL)
        AND EXISTS (
            SELECT 1 FROM jsonb_array_elements(sr.conflicting_actions) ca
            WHERE ca->>'section' = _section AND ca->>'action' = _action
        )
    LOOP
        IF EXISTS (
            SELECT 1 FROM public.activity_logs al
            CROSS JOIN jsonb_array_elements(_violation.conflicting_actions) ca
            WHERE al.user_id = _user_id
            AND al.entity_id = _entity_id::TEXT
            AND al.entity_type = ca->>'section'
            AND al.action = ca->>'action'
            AND NOT (ca->>'section' = _section AND ca->>'action' = _action)
        ) THEN
            RETURN jsonb_build_object(
                'violated', true,
                'rule_id', _violation.id,
                'rule_name', _violation.name,
                'message', 'لا يمكنك تنفيذ هذا الإجراء بسبب قواعد فصل المهام: ' || _violation.name
            );
        END IF;
    END LOOP;
    
    RETURN jsonb_build_object('violated', false);
END;
$function$;

-- get_sidebar_counts : 8 refs qualified | baseline md5(prosrc)=66b757f133422c699335bebdf94ba9e4
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_sidebar_counts'
         and pg_get_function_identity_arguments(p.oid) = '') is distinct from '66b757f133422c699335bebdf94ba9e4' then
    raise exception 'BASELINE_MISMATCH: get_sidebar_counts changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_sidebar_counts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant_id UUID;
  _user_id UUID;
  _result jsonb;
  _low_stock_count INTEGER;
BEGIN
  _tenant_id := get_current_tenant();
  _user_id := auth.uid();
  
  -- Calculate low stock count server-side
  SELECT COUNT(*) INTO _low_stock_count
  FROM public.products p
  WHERE p.tenant_id = _tenant_id
    AND p.min_stock IS NOT NULL
    AND (
      SELECT COALESCE(SUM(ps.quantity), 0)
      FROM public.product_stock ps
      WHERE ps.product_id = p.id
    ) < p.min_stock;

  SELECT jsonb_build_object(
    'pending_invoices', (
      SELECT COUNT(*) FROM public.invoices 
      WHERE tenant_id = _tenant_id AND payment_status IN ('pending', 'partial')
    ),
    'pending_sales_orders', (
      SELECT COUNT(*) FROM public.sales_orders 
      WHERE tenant_id = _tenant_id AND status IN ('pending', 'draft')
    ),
    'unread_notifications', (
      SELECT COUNT(*) FROM public.notifications 
      WHERE user_id = _user_id AND is_read = false AND tenant_id = _tenant_id
    ),
    'low_stock_alerts', _low_stock_count,
    'open_tasks', (
      SELECT COUNT(*) FROM public.tasks 
      WHERE tenant_id = _tenant_id AND is_completed = false
    ),
    'pending_quotations', (
      -- H15/6.4: من quotes لا من quotations الميت (صفر دايمًا). «قيد العمل» = draft + sent.
      SELECT COUNT(*) FROM public.quotes
      WHERE tenant_id = _tenant_id AND status::text IN ('draft', 'sent')
    ),
    'pending_purchase_orders', (
      SELECT COUNT(*) FROM public.purchase_orders 
      WHERE tenant_id = _tenant_id AND status IN ('pending', 'draft')
    )
  ) INTO _result;

  RETURN _result;
END;
$function$;

-- log_bulk_operation : 1 refs qualified | baseline md5(prosrc)=7798e4686f88de56f4c93d3cae01602c
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'log_bulk_operation'
         and pg_get_function_identity_arguments(p.oid) = '_action text, _entity_type text, _entity_ids uuid[], _details jsonb') is distinct from '7798e4686f88de56f4c93d3cae01602c' then
    raise exception 'BASELINE_MISMATCH: log_bulk_operation changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _user_id UUID := auth.uid();
  _tenant_id UUID := get_current_tenant();
  _id UUID;
BEGIN
  FOREACH _id IN ARRAY _entity_ids
  LOOP
    INSERT INTO public.activity_logs (user_id, action, entity_type, entity_id, entity_name, new_values, tenant_id)
    VALUES (_user_id, _action, _entity_type, _id::text, 'bulk_operation', _details, _tenant_id);
  END LOOP;
END;
$function$;

-- needs_approval : 1 refs qualified | baseline md5(prosrc)=6e86d101b6257b51e4a6f3f70863d2b3
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'needs_approval'
         and pg_get_function_identity_arguments(p.oid) = '_entity_type text, _amount numeric') is distinct from '6e86d101b6257b51e4a6f3f70863d2b3' then
    raise exception 'BASELINE_MISMATCH: needs_approval changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.needs_approval(_entity_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM public.approval_chains
        WHERE entity_type = _entity_type
        AND (tenant_id = get_current_tenant() OR tenant_id IS NULL)
        AND is_active = true
        AND amount_threshold <= _amount
    )
$function$;

-- get_approval_chain : 1 refs qualified | baseline md5(prosrc)=41eef156d60bc1d0933323ddd831e585
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_approval_chain'
         and pg_get_function_identity_arguments(p.oid) = '_entity_type text, _amount numeric') is distinct from '41eef156d60bc1d0933323ddd831e585' then
    raise exception 'BASELINE_MISMATCH: get_approval_chain changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_approval_chain(_entity_type text, _amount numeric)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT id FROM public.approval_chains
    WHERE entity_type = _entity_type
    AND (tenant_id = get_current_tenant() OR tenant_id IS NULL)
    AND is_active = true
    AND amount_threshold <= _amount
    ORDER BY amount_threshold DESC
    LIMIT 1
$function$;

-- get_customer_health_score : 0 refs qualified | baseline md5(prosrc)=69838b0d8c0d94c6e88dd2696b21dc22
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_customer_health_score'
         and pg_get_function_identity_arguments(p.oid) = '_customer_id uuid') is distinct from '69838b0d8c0d94c6e88dd2696b21dc22' then
    raise exception 'BASELINE_MISMATCH: get_customer_health_score changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_customer_health_score(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_health_score(_customer_id);
END; $function$;

-- get_supplier_chart_data : 7 refs qualified | baseline md5(prosrc)=81755d0d03f172d98a0092daa099b204
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_supplier_chart_data'
         and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid') is distinct from '81755d0d03f172d98a0092daa099b204' then
    raise exception 'BASELINE_MISMATCH: get_supplier_chart_data changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_supplier_chart_data(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _monthly_data jsonb;
  _top_products jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Monthly totals (purchase orders & payments)
  SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.month), '[]'::jsonb)
  INTO _monthly_data
  FROM (
    SELECT
      TO_CHAR(d.month, 'YYYY-MM') AS month,
      COALESCE(po.total, 0) AS purchase_total,
      COALESCE(po.cnt, 0) AS purchase_count,
      COALESCE(pay.total, 0) AS payment_total,
      COALESCE(pay.cnt, 0) AS payment_count
    FROM (
      SELECT DISTINCT DATE_TRUNC('month', created_at) AS month
      FROM public.purchase_orders WHERE supplier_id = _supplier_id
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM public.supplier_payments WHERE supplier_id = _supplier_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM public.purchase_orders WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) po ON po.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM public.supplier_payments WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) pay ON pay.month = d.month
    ORDER BY d.month DESC
    LIMIT 24
  ) m;

  -- Top products purchased from this supplier
  SELECT COALESCE(jsonb_agg(row_to_json(tp) ORDER BY tp.total_cost DESC), '[]'::jsonb)
  INTO _top_products
  FROM (
    SELECT
      p.name AS product_name,
      SUM(poi.quantity) AS total_quantity,
      SUM(poi.total_price) AS total_cost
    FROM public.purchase_order_items poi
    JOIN public.purchase_orders po ON po.id = poi.purchase_order_id
    JOIN public.products p ON p.id = poi.product_id
    WHERE po.supplier_id = _supplier_id
    GROUP BY p.id, p.name
    ORDER BY total_cost DESC
    LIMIT 10
  ) tp;

  RETURN jsonb_build_object(
    'monthly_data', _monthly_data,
    'top_products', _top_products
  );
END;
$function$;

-- get_supplier_aging : 3 refs qualified | baseline md5(prosrc)=f0ce7f07bf67bbb88fa1e45e71bbe9f2
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_supplier_aging'
         and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid') is distinct from 'f0ce7f07bf67bbb88fa1e45e71bbe9f2' then
    raise exception 'BASELINE_MISMATCH: get_supplier_aging changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30 AND outstanding > 0)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60 AND outstanding > 0)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90 AND outstanding > 0)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90 AND outstanding > 0)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*) FILTER (WHERE outstanding > 0)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - po.created_at::timestamp))::integer AS days,
      GREATEST(0, po.total_amount - COALESCE((
        SELECT SUM(sp.amount) FROM public.supplier_payments sp 
        WHERE sp.supplier_id = po.supplier_id
      ) * (po.total_amount / NULLIF((
        SELECT SUM(po2.total_amount) FROM public.purchase_orders po2 WHERE po2.supplier_id = po.supplier_id
      ), 0)), 0)) AS outstanding
    FROM public.purchase_orders po
    WHERE po.supplier_id = _supplier_id
      AND po.status NOT IN ('cancelled')
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

-- get_supplier_health_score : 8 refs qualified | baseline md5(prosrc)=d8b2f4d1f162cdf0e7f011d4cd4d9f76
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_supplier_health_score'
         and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid') is distinct from 'd8b2f4d1f162cdf0e7f011d4cd4d9f76' then
    raise exception 'BASELINE_MISMATCH: get_supplier_health_score changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _rating integer;
  _total_purchases numeric;
  _total_payments numeric;
  _total_outstanding numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _rating_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get supplier basics
  SELECT s.credit_limit, s.current_balance, COALESCE(s.rating, 0)
  INTO _credit_limit, _current_balance, _rating
  FROM public.suppliers s WHERE s.id = _supplier_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Supplier not found');
  END IF;

  -- Totals
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_purchases FROM public.purchase_orders WHERE supplier_id = _supplier_id AND status != 'cancelled';
  SELECT COALESCE(SUM(amount), 0) INTO _total_payments FROM public.supplier_payments WHERE supplier_id = _supplier_id;
  _total_outstanding := GREATEST(0, _total_purchases - _total_payments);

  -- Credit usage score (30%)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بالسداد قبل طلبات جديدة');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان محدد — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30%)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (sp.payment_date::timestamp - po.created_at::timestamp)) / 86400)
  ))
  INTO _dso
  FROM public.supplier_payments sp
  JOIN public.purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  IF _dso IS NOT NULL THEN
    IF _dso > 90 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع جداً (+90 يوم)');
    ELSIF _dso > 60 THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع (+60 يوم)');
    ELSIF _dso > 30 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (20%)
  SELECT COALESCE(SUM(
    GREATEST(0, po.total_amount - COALESCE(
      (SELECT SUM(sp2.amount) FROM public.supplier_payments sp2 WHERE sp2.supplier_id = po.supplier_id)
      * (po.total_amount / NULLIF((SELECT SUM(po2.total_amount) FROM public.purchase_orders po2 WHERE po2.supplier_id = po.supplier_id AND po2.status != 'cancelled'), 0))
    , 0))
  ), 0)
  INTO _overdue_90_amount
  FROM public.purchase_orders po
  WHERE po.supplier_id = _supplier_id
    AND po.status != 'cancelled'
    AND EXTRACT(DAY FROM (now() - po.created_at::timestamp)) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من المستحقات متأخرة +90 يوم');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'مستحقات متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Rating score (20%) — unique to suppliers
  IF _rating >= 4 THEN
    _rating_score := 100;
  ELSIF _rating = 3 THEN
    _rating_score := 70;
  ELSIF _rating = 2 THEN
    _rating_score := 40;
    _recommendations := array_append(_recommendations, 'تقييم المورد منخفض — يُنصح بمراجعة الأداء');
  ELSIF _rating = 1 THEN
    _rating_score := 15;
    _recommendations := array_append(_recommendations, 'تقييم المورد سيء — يُنصح بالبحث عن بدائل');
  ELSE
    _rating_score := 50; -- No rating set
  END IF;

  -- Weighted final score: credit 30%, dso 30%, aging 20%, rating 20%
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.2) + (_rating_score * 0.2));

  _grade := CASE
    WHEN _final_score >= 80 THEN 'excellent'
    WHEN _final_score >= 60 THEN 'good'
    WHEN _final_score >= 40 THEN 'warning'
    ELSE 'critical'
  END;

  RETURN jsonb_build_object(
    'score', _final_score,
    'grade', _grade,
    'credit_score', _credit_score,
    'dso_score', _dso_score,
    'aging_score', _aging_score,
    'rating_score', _rating_score,
    'dso', _dso,
    'rating', _rating,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;

-- get_supplier_statement : 2 refs qualified | baseline md5(prosrc)=17321a83d959180fd5d7ca8dbffa0e50
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_supplier_statement'
         and pg_get_function_identity_arguments(p.oid) = '_supplier_id uuid, _date_from date, _date_to date') is distinct from '17321a83d959180fd5d7ca8dbffa0e50' then
    raise exception 'BASELINE_MISMATCH: get_supplier_statement changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  RETURN QUERY
  WITH all_entries AS (
    -- Purchase Orders (debit - we owe the supplier)
    SELECT
      po.created_at AS entry_date,
      'أمر شراء'::text AS entry_type,
      po.order_number AS reference,
      po.total_amount AS debit,
      0::numeric AS credit,
      CASE po.status
        WHEN 'completed' THEN 'مكتمل'
        WHEN 'approved' THEN 'معتمد'
        WHEN 'pending' THEN 'معلق'
        ELSE po.status
      END AS status
    FROM public.purchase_orders po
    WHERE po.supplier_id = _supplier_id

    UNION ALL

    -- Supplier Payments (credit - we paid the supplier)
    SELECT
      sp.payment_date::timestamptz AS entry_date,
      'دفعة'::text AS entry_type,
      sp.payment_number AS reference,
      0::numeric AS debit,
      sp.amount AS credit,
      'مسدد'::text AS status
    FROM public.supplier_payments sp
    WHERE sp.supplier_id = _supplier_id
  ),
  filtered AS (
    SELECT * FROM all_entries ae
    WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
      AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
    ORDER BY ae.entry_date ASC, ae.entry_type ASC
  )
  SELECT
    f.entry_date,
    f.entry_type,
    f.reference,
    f.debit,
    f.credit,
    SUM(f.debit - f.credit) OVER (ORDER BY f.entry_date ASC, f.entry_type ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance,
    f.status
  FROM filtered f;
END;
$function$;

-- get_customer_chart_data : 0 refs qualified | baseline md5(prosrc)=d29095f82f35c0f1001b273aadb35b91
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_customer_chart_data'
         and pg_get_function_identity_arguments(p.oid) = '_customer_id uuid') is distinct from 'd29095f82f35c0f1001b273aadb35b91' then
    raise exception 'BASELINE_MISMATCH: get_customer_chart_data changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_customer_chart_data(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_chart_data(_customer_id);
END; $function$;

-- get_customer_aging : 0 refs qualified | baseline md5(prosrc)=9c3a08e6e30704c08f8da7f87cfd5c20
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'get_customer_aging'
         and pg_get_function_identity_arguments(p.oid) = '_customer_id uuid') is distinct from '9c3a08e6e30704c08f8da7f87cfd5c20' then
    raise exception 'BASELINE_MISMATCH: get_customer_aging changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_aging(_customer_id);
END; $function$;

-- log_slow_query : 1 refs qualified | baseline md5(prosrc)=7266f758efbd292c61f0534d9dadaaa6
do $guard$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'log_slow_query'
         and pg_get_function_identity_arguments(p.oid) = '_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb') is distinct from '7266f758efbd292c61f0534d9dadaaa6' then
    raise exception 'BASELINE_MISMATCH: log_slow_query changed since this bundle was generated; regenerate instead of applying';
  end if;
end
$guard$;
CREATE OR REPLACE FUNCTION public.log_slow_query(_endpoint text, _duration_ms numeric, _query_name text DEFAULT NULL::text, _metadata jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF _duration_ms < 500 THEN RETURN; END IF;
  INSERT INTO public.slow_queries_log (tenant_id, user_id, endpoint, query_name, duration_ms, metadata)
  VALUES (get_current_tenant(), auth.uid(), _endpoint, _query_name, _duration_ms, _metadata);
END;
$function$;

