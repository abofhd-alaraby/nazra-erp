-- ============================================================================
-- جسم _money_impl_get_dashboard_overview الجاهز لمولّد المصالحة (20261231130000).
-- مصدره: supabase/migrations/20261231023000_w2_d1_dashboard_tenant_scope.sql
-- (الـ$body$ جوه $install$، بعد تثبيت نطاق الشركة + نافذة الاتساق + علامة integrity).
--
-- ليه الملف ده موجود: المولّد بياخد تعريفًا **حرفيًا** من الشجرة، وجسم الحزمة
-- بيتبني جوه DO block بـformat()، فالمولّد مايشوفهوش. لو اتولّد من تعريف قديم،
-- إصلاح الحزمة بيضيع. فده النص اللي المفروض يتولّد منه — مرة واحدة، مش مرتين.
--
-- علامات لازم تفضل موجودة (حارس scripts/w2d1-single-source.mjs بيرفض من غيرها):
--   * ii.tenant_id = v_tenant
--   * 'integrity'
-- ============================================================================
-- ----------------------------------------------------------------------------
-- (مراجعة #100، البند ٤) لقطة التراجع: تعريف الجسم الداخلي **قبل** الاستبدال،
-- وبصمة الغلاف العام بعد الحزمة. البصمة بتتسجل وقت التطبيق، مش ثابت مكتوب
-- بالإيد في التراجع — الثابت المكتوب بالإيد بيبقى قديم أول ما الغلاف يتولّد من
-- جديد، والتراجع ساعتها بيرفض غلط أو (أسوأ) بيمرّ على تعريف اتغيّر.
-- ----------------------------------------------------------------------------
create table if not exists private.w2money_impl_snapshot (
  run_tag             text primary key,
  target_signature    text not null,
  wrapper_signature   text,
  existed             boolean not null,
  definition          text,
  post_fingerprint    text,
  wrapper_fingerprint text
);
revoke all on private.w2money_impl_snapshot from public, anon, authenticated;

do $$
declare
  _tag     constant text := 'MONEY-IMPL-20261231130000';
  _target  constant text := 'public._money_impl_get_dashboard_overview()';
  _wrapper constant text := 'public.get_dashboard_overview()';
  _def     text;
  _wrap    text;
begin
  if exists (select 1 from private.w2money_impl_snapshot where run_tag = _tag) then
    raise exception '20261231130000: لقطة التشغيل موجودة بالفعل (%) — مش هكتب فوق أساس', _tag;
  end if;

  if to_regprocedure(_target) is not null then
    _def := pg_get_functiondef(to_regprocedure(_target));
  end if;
  if to_regprocedure(_wrapper) is not null then
    _wrap := md5(pg_get_functiondef(to_regprocedure(_wrapper)));
  end if;

  insert into private.w2money_impl_snapshot
    (run_tag, target_signature, wrapper_signature, existed, definition, wrapper_fingerprint)
  values (_tag, _target, _wrapper, _def is not null, _def, _wrap);
end $$;

CREATE OR REPLACE FUNCTION public._money_impl_get_dashboard_overview()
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
  v_suspect int := 0;
  v_denom_gap int := 0;
  v_thirty timestamptz := now() - interval '30 days';
  v_sixty timestamptz := now() - interval '60 days';
  v_ninety timestamptz := now() - interval '90 days';
  v_six_months_start timestamptz := date_trunc('month', now() - interval '5 months');
  v_today_start timestamptz := date_trunc('day', now());
  v_month_start timestamptz := date_trunc('month', now());
BEGIN
  -- (البند ١) مرجع واحد للشركة: نفس الدالة اللي سياسات RLS بتستخدمها، وبترفض
  -- الحساب الموقوف (ACCOUNT_INACTIVE). get_user_tenant_id كانت بتتخطى الفحص ده.
  v_tenant := public.get_current_tenant();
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

  -- W2-D1 (مراجعة #96، البند ٢): بند مشاور على شركة تانية = حجب الحقول المتأثرة بس.
  -- اللوحة ترجع عادية وكل العدادات من صفوف الشركة النشطة بس (مفيش رقم بيعدّي من
  -- شركة تانية)، لكن حقول الهامش بتبقى NULL: هامش ناقص يبان كامل غلط أكبر من غيابه.
  -- التفاصيل بتتسجل للسيرفر، والمستدعي بيشوف علامة محايدة بس — مش تفاصيل بنية البيانات.
  -- (مراجعة #96، قرار منتج ٣١ ديسمبر) نافذة الفحص = نافذة المؤشر نفسها (الشهر الحالي).
  -- صف قديم خارج الشهر مالوش علاقة بالهامش الحالي، وحجب رقم سليم بسببه بيخلي المؤشر
  -- ما يتقراش أبدًا — والأمان اللي بيخلي الرقم ما يتقراش مش أمان.

  -- (مراجعة #96، البند ٢) **نفس مجموعة الصفوف** اللي الهامش بيحسب عليها بالحرف:
  -- نفس شرط الاعتماد (`is_approved_invoice`)، ونفس `ii.tenant_id = v_tenant`،
  -- ونفس `LEFT JOIN products ... AND p.tenant_id = v_tenant`. الفحص الأوسع كان
  -- بيحجب هامشًا مش داخل فيه أصلًا: فاتورة غير معتمدة، أو بند مش من صفوف شركتنا.
  -- اللي بيفضل مشتبهًا هو البند اللي **داخل** حساب الهامش ومنتجه مش من شركتنا —
  -- ساعتها الـLEFT JOIN بياخد تكلفة صفر والهامش بيطلع أكبر من الحقيقة.
  SELECT count(*) INTO v_suspect
  FROM invoice_items ii
    JOIN invoices inv ON inv.id = ii.invoice_id
    LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
   WHERE ii.tenant_id = v_tenant
     AND inv.tenant_id = v_tenant
     AND inv.created_at >= v_month_start
     AND public.is_approved_invoice(inv.status, inv.approval_status)
     AND ii.product_id IS NOT NULL
     AND p.id IS NULL;

  -- (مراجعة #96، قرار ٣١ ديسمبر) ثغرة المقام: بند **مش من صفوف شركتنا** (ii.tenant_id
  -- مختلف أو فاضي) على فاتورة معتمدة في الشهر — البند مش داخل الهامش ولا الفحص،
  -- لكن إجمالي فاتورته **داخل** مقام النسبة (mtd_revenue). النسبة ساعتها بتقارن
  -- بسط ومقام من مجموعتين مختلفتين، فبتطلع رقم مش اللي بيبان. مش بنلمس الحساب
  -- (شيل إجمالي الفاتورة من المقام قرار أكبر) — بنعلّم النسبة كجزئية.
  SELECT count(*) INTO v_denom_gap
  FROM invoice_items ii
    JOIN invoices inv ON inv.id = ii.invoice_id
   WHERE inv.tenant_id = v_tenant
     AND inv.created_at >= v_month_start
     AND public.is_approved_invoice(inv.status, inv.approval_status)
     AND ii.tenant_id IS DISTINCT FROM v_tenant;

  -- (مراجعة #96) سطر لوج واحد لكل شركة في المعاملة الواحدة — اللوحة بتتنادى كتير،
  -- وتكرار نفس السطر مش بيضيف دليل، بيغرق اللي بيدوّر.
  IF v_suspect > 0 OR v_denom_gap > 0 THEN
    IF coalesce(current_setting('w2d1.integrity_logged', true), '') IS DISTINCT FROM v_tenant::text THEN
      RAISE LOG 'DASHBOARD_DATA_INCOMPLETE: شركة % — بنود مشتبهة % (هامش محجوب) · بنود بره مجموعة الهامش وجوه المقام % (نسبة محجوبة)', v_tenant, v_suspect, v_denom_gap;
      PERFORM set_config('w2d1.integrity_logged', v_tenant::text, true);
    END IF;
  END IF;

  IF v_suspect = 0 THEN
    SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0) INTO v_gross_margin_value
    FROM invoice_items ii
    JOIN invoices inv ON inv.id = ii.invoice_id
    LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
    WHERE ii.tenant_id = v_tenant
      AND inv.tenant_id = v_tenant
      AND inv.created_at >= v_month_start
      AND public.is_approved_invoice(inv.status, inv.approval_status);

    v_gross_margin_pct := CASE WHEN v_mtd_revenue > 0 THEN ROUND((v_gross_margin_value / v_mtd_revenue * 100)::numeric, 1) ELSE 0 END;
  ELSE
    v_gross_margin_value := NULL;
    v_gross_margin_pct := NULL;
  END IF;

  -- النسبة بتتحجب لما البسط والمقام ما يبقوش من نفس المجموعة (ثغرة المقام)،
  -- حتى لو الهامش نفسه سليم.
  IF v_suspect = 0 AND v_denom_gap > 0 THEN
    v_gross_margin_pct := NULL;
  END IF;

  RETURN jsonb_build_object(
    'customers_count', v_customers, 'products_count', v_products,
    'invoices_count', v_invoices, 'quotations_count', v_quotations,
    'current_period_invoices', v_current_period, 'previous_period_invoices', v_previous_period,
    'monthly_sales', v_monthly, 'today_revenue', v_today_revenue, 'mtd_revenue', v_mtd_revenue,
    'outstanding_ar', v_outstanding_ar, 'overdue_ar', v_overdue_ar,
    'cash_balance', v_cash_balance, 'pending_approvals', v_pending_approvals,
    'dso_days', v_dso,
    'gross_margin_value', CASE WHEN v_gross_margin_value IS NULL THEN NULL ELSE ROUND(v_gross_margin_value::numeric, 2) END,
    'gross_margin_pct', v_gross_margin_pct,
    -- البند ٢: علامة صريحة بدل رقم ناقص. الحقول المتأثرة مذكورة بالاسم.
    'integrity', jsonb_build_object(
      'suspect_rows', v_suspect,
      'partial_fields', CASE
        WHEN v_suspect > 0 THEN jsonb_build_array('gross_margin_value', 'gross_margin_pct')
        WHEN v_denom_gap > 0 THEN jsonb_build_array('gross_margin_pct')
        ELSE '[]'::jsonb END,
      'code', CASE WHEN v_suspect > 0 OR v_denom_gap > 0 THEN 'DASHBOARD_DATA_INCOMPLETE' ELSE NULL END),
    -- البند ١: الشركة اللي اتقرأت أرقامها ظاهرة في النتيجة — قابلة للفحص.
    'tenant', jsonb_build_object('id', v_tenant,
                                 'name', (SELECT t.name FROM public.tenants t WHERE t.id = v_tenant))
  );
END;
$function$;

update private.w2money_impl_snapshot
   set post_fingerprint = md5(pg_get_functiondef(to_regprocedure(target_signature)))
 where run_tag = 'MONEY-IMPL-20261231130000';
