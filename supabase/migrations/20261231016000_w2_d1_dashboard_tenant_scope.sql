-- ============================================================================
-- W2-D1 · get_dashboard_overview — نطاق الشركة على مساري البنود والمنتجات
-- ----------------------------------------------------------------------------
-- **نطاق الحزمة: نطاق الشركة فقط.** بوابة المال **مش** جزء من الحزمة دي:
-- التعريف اللي بيعرّفها موجود في `20261216151000_invoice_money_rpc_gate.sql:772`
-- و`20261231010000_functions_reconcile_published.sql:789` (فرع المصالحة)، وأنا
-- مش بفتح مالك تاني لنفس الدالة.
-- **الأساس:** `20261228182000_h15_quote_counters.sql:62` — آخر تعريف على main.
-- الفرق: `invoice_items` بقى عليه فلتر شركة صريح، و`products` في الـJOIN بقى
-- عليه شرط شركة، والتعارض بين الشركات بقى استثناء صريح بدل ما يعدّي في الهامش.
-- **تحذير مالك واحد:** لو فرع المصالحة اتدمج، `get_dashboard_overview` بيبقى
-- غلاف حول `_money_impl_get_dashboard_overview()` — وده جسم مش موجود في
-- المستودع، فالإصلاح ده لازم ينتقل للجسم الداخلي وإلا الغلاف هيغطّيه.
-- تراجع: supabase/rollbacks/20261231016000_w2_d1_dashboard_tenant_scope_rollback.sql
-- ============================================================================
begin;

create table if not exists private.w2d1_definition_snapshot (
  run_tag text not null, object_name text not null, signature text, definition text,
  primary key (run_tag, object_name));

delete from private.w2d1_definition_snapshot where run_tag = 'W2-D1';

insert into private.w2d1_definition_snapshot (run_tag, object_name, signature, definition)
select 'W2-D1', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p where p.oid = to_regprocedure('public.get_dashboard_overview()');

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
  SELECT COUNT(*) INTO v_quotations FROM quotes WHERE tenant_id = v_tenant;

  IF v_customers IS NULL THEN
    SELECT COUNT(*) INTO v_customers FROM customers WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_products  FROM products  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_invoices  FROM invoices  WHERE tenant_id = v_tenant;
    -- H15/6.4: quotations جدول ميت — المصدر quotes
    SELECT COUNT(*) INTO v_quotations FROM quotes WHERE tenant_id = v_tenant;
  END IF;

  SELECT COUNT(*) INTO v_current_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_thirty;
  SELECT COUNT(*) INTO v_previous_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_sixty AND created_at < v_thirty;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('month', to_char(month_start, 'YYYY-MM'), 'sales', total_sales) ORDER BY month_start), '[]'::jsonb)
  INTO v_monthly
  FROM (
    SELECT date_trunc('month', created_at) AS month_start, COALESCE(SUM(total_amount), 0)::numeric AS total_sales
    FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_six_months_start AND public.is_approved_invoice(status, approval_status)
    GROUP BY date_trunc('month', created_at)
  ) m;

  SELECT COALESCE(SUM(total_amount), 0) INTO v_today_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_today_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(total_amount), 0) INTO v_mtd_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_month_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_outstanding_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_overdue_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND due_date IS NOT NULL AND due_date < CURRENT_DATE AND public.is_approved_invoice(status, approval_status);
  -- Cash balance comes from the ledger (cash 1110 + banks 1120), which every
  -- payment and receipt already posts to. cash_registers stays as a fallback
  -- for tenants that keep registers instead of ledger postings.
  SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
  FROM chart_of_accounts WHERE tenant_id = v_tenant AND code IN ('1110', '1120');
  IF v_cash_balance = 0 THEN
    SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
    FROM cash_registers WHERE tenant_id = v_tenant AND is_active = true;
  END IF;
  SELECT COUNT(*) INTO v_pending_approvals FROM invoices WHERE tenant_id = v_tenant AND approval_status = 'pending';
  SELECT COALESCE(SUM(total_amount), 0) INTO v_credit_sales_90 FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_ninety AND public.is_approved_invoice(status, approval_status);

  v_dso := CASE WHEN v_credit_sales_90 > 0 THEN ROUND((v_outstanding_ar / v_credit_sales_90 * 90)::numeric, 1) ELSE 0 END;

  -- W2-D1: فلتر شركة صريح على بنود الفاتورة + شرط شركة على المنتج في الـJOIN.
  -- البند اللي منتجه من شركة تانية = استثناء صريح: صفر هامش رقم كاذب، والاستبعاد
  -- الصامت بيمنع صاحب البيانات من إنه يعرف إن فيه صف مكسور.
  IF EXISTS (
    SELECT 1 FROM invoice_items ii
      JOIN invoices inv ON inv.id = ii.invoice_id
     WHERE inv.tenant_id = v_tenant
       AND (ii.tenant_id IS DISTINCT FROM v_tenant
            OR EXISTS (SELECT 1 FROM products p2
                        WHERE p2.id = ii.product_id AND p2.tenant_id IS DISTINCT FROM v_tenant))
  ) THEN
    RAISE EXCEPTION 'DASHBOARD_TENANT_MISMATCH: بنود فواتير في شركتك بتشاور على شركة تانية'
      USING ERRCODE = '42501',
            HINT = 'راجع بنود الفواتير ومنتجاتها قبل ما تعتمد أرقام الهامش.';
  END IF;

  SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0) INTO v_gross_margin_value
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
  WHERE ii.tenant_id = v_tenant
    AND inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND public.is_approved_invoice(inv.status, inv.approval_status);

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

do $$
declare _defs int; _d text;
begin
  select count(*) into _defs from private.w2d1_definition_snapshot where run_tag = 'W2-D1';
  if _defs <> 1 then raise exception 'W2-D1 فشل التحقق: لقطة التعريف % بدل ١', _defs; end if;
  select pg_get_functiondef('public.get_dashboard_overview()'::regprocedure) into _d;
  if _d !~ 'ii\.tenant_id = v_tenant' then raise exception 'W2-D1: فلتر شركة بنود الفاتورة مش موجود'; end if;
  if _d !~ 'p\.tenant_id = v_tenant' then raise exception 'W2-D1: شرط شركة المنتج مش موجود'; end if;
  if _d ~ 'can_view_money' then raise exception 'W2-D1: الحزمة دي مش بتلمس بوابة المال'; end if;
  perform set_config('request.jwt.claim.sub', '', true);
  if (public.get_dashboard_overview()->>'error') is distinct from 'no_tenant' then
    raise exception 'W2-D1: مسار الخدمة من غير هوية ما رجّعش no_tenant';
  end if;
  raise notice 'W2-D1: نطاق الشركة مثبت على المسارين · بوابة المال مش متلمسة';
end $$;

commit;
