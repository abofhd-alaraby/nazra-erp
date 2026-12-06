-- د-6 (خيار أ): الفاتورة الجديدة تتحسب إيراد ومستحق فورًا، والتقارير تقرأ من تعريف واحد للاعتماد.
-- المرجع: قرار محمد عبر main في 2026-12-06 10:17:59 («د-6 = خيار (أ) بالكامل»).
--
-- 1) is_approved_invoice: الاعتماد = approval_status = 'approved' مع استثناء الملغاة.
--    (void_invoice بيحوّل status لـcancelled وما بيلمسش approval_status، فبدون الاستثناء
--     الفاتورة الملغاة كانت هتفضل محسوبة في الإيراد.)
-- 2) save_invoice_with_items: مسار الإنشاء بيكتب approval_status='approved' مع الفاتورة،
--    وstatus يفضل زي ما الشاشة بعتته (draft/pending) — التزامن مش بيتفعّل غير على UPDATE.
-- 3) دوال التقارير بتستخدم is_approved_invoice بدل الخلط القديم بين status وapproval_status.
-- الأجسام مأخوذة من كتالوج قاعدة البيانات الحية (pg_get_functiondef) ومعدّلة بالحد الأدنى.

CREATE OR REPLACE FUNCTION public.is_approved_invoice(_status document_status, _approval text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select coalesce(_approval, '') = 'approved' and _status <> 'cancelled'::document_status;
$function$;

CREATE OR REPLACE FUNCTION public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_id     uuid;
  v_tenant uuid := public.get_current_tenant();
  v_action text := CASE WHEN p_id IS NULL THEN 'create' ELSE 'edit' END;
  v_stored_status text;
  v_stored_method payment_method;
  v_status document_status;
  v_method       payment_method;
  v_total        numeric;
  v_customer     uuid;
  v_paid         numeric := 0;
  v_pay_status   payment_status := 'pending'::payment_status;
  v_has_payments boolean := false;
  v_register     uuid;
  v_reg_count    int;
  v_existing_reg uuid;
  v_payment_id   uuid;
  v_inv_number   text;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text, payment_method INTO v_stored_status, v_stored_method
      FROM public.invoices WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found or access denied'; END IF;
    IF v_stored_status IN ('completed','cancelled') OR private.has_posted_journal('invoice', p_id) THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: invoices % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- a payment locks the method: a cash invoice with a receipt cannot become a deferred one
  IF p_id IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM public.payments WHERE invoice_id = p_id AND tenant_id = v_tenant)
      INTO v_has_payments;
    IF v_has_payments
       AND p_header ? 'payment_method'
       AND NULLIF(p_header->>'payment_method','') IS NOT NULL
       AND (p_header->>'payment_method')::payment_method IS DISTINCT FROM v_stored_method THEN
      RAISE EXCEPTION 'PAYMENT_METHOD_LOCKED: invoice % has payments, the payment method cannot change', p_id
        USING ERRCODE = 'check_violation';
    END IF;
    -- the drawer of a receipt is fixed once it exists
    IF v_has_payments AND p_header ? 'cash_register_id'
       AND NULLIF(p_header->>'cash_register_id','') IS NOT NULL THEN
      SELECT p.cash_register_id INTO v_existing_reg
        FROM public.payments p
       WHERE p.invoice_id = p_id AND p.tenant_id = v_tenant AND p.cash_register_id IS NOT NULL
       LIMIT 1;
      IF v_existing_reg IS NOT NULL
         AND (p_header->>'cash_register_id')::uuid IS DISTINCT FROM v_existing_reg THEN
        RAISE EXCEPTION 'PAYMENT_REGISTER_LOCKED: invoice % already has a receipt in another register', p_id
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  -- header field policy (equal-or-reject; observe phase ignores and logs)
  v_status := CASE WHEN p_header->>'status' IN ('draft','pending') THEN (p_header->>'status')::document_status ELSE NULL END;
  PERFORM private.enforce_field('save_invoice_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'pending') END, v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','payment_status', p_header->>'payment_status', COALESCE((SELECT payment_status::text FROM public.invoices WHERE id=p_id),'pending'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','paid_amount', p_header->>'paid_amount', COALESCE((SELECT paid_amount::text FROM public.invoices WHERE id=p_id),'0'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','created_by', NULLIF(p_header->>'created_by',''), COALESCE((SELECT created_by::text FROM public.invoices WHERE id=p_id), auth.uid()::text), v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_invoice_with_items', p_header, p_items, v_tenant, p_id);

  IF p_id IS NULL THEN
    v_method   := COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method);
    v_total    := COALESCE((p_header->>'total_amount')::numeric, 0);
    v_customer := (p_header->>'customer_id')::uuid;
    -- cash is collected at the counter: the invoice is created already paid and the
    -- receipt row is written in the same transaction. Full amount only; a partial
    -- cash payment is recorded later from the payments screen.
    IF v_method = 'cash' AND v_total > 0 THEN
      v_paid := v_total;
      v_pay_status := 'paid'::payment_status;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, paid_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'pending'::document_status),
      v_pay_status,
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      v_paid,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant,
      'approved'
    )
    RETURNING id, invoice_number INTO v_id, v_inv_number;

    IF v_paid > 0 THEN
      -- which drawer took the money: the header may name one, otherwise a company with a
      -- single active register gets it automatically, and more than one is refused
      v_register := NULLIF(p_header->>'cash_register_id','')::uuid;
      IF v_register IS NULL THEN
        SELECT count(*) INTO v_reg_count
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active;
        IF v_reg_count = 0 THEN
          RAISE EXCEPTION 'NO_CASH_REGISTER: مفيش خزنة نشطة لتسجيل التحصيل النقدي'
            USING ERRCODE = 'check_violation';
        ELSIF v_reg_count > 1 THEN
          RAISE EXCEPTION 'CASH_REGISTER_REQUIRED: اختر الخزنة'
            USING ERRCODE = 'check_violation';
        END IF;
        SELECT id INTO v_register
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active LIMIT 1;
      ELSE
        IF NOT EXISTS (SELECT 1 FROM public.cash_registers r
                        WHERE r.id = v_register AND r.tenant_id = v_tenant AND r.is_active) THEN
          RAISE EXCEPTION 'CASH_REGISTER_INVALID: الخزنة غير موجودة أو موقوفة'
            USING ERRCODE = 'check_violation';
        END IF;
      END IF;

      INSERT INTO public.payments (
        invoice_id, customer_id, amount, payment_method, payment_date, notes, created_by, tenant_id, cash_register_id
      ) VALUES (
        v_id, v_customer, v_paid, 'cash'::payment_method, CURRENT_DATE,
        'دفعة تلقائية — فاتورة نقدية', auth.uid(), v_tenant, v_register
      ) RETURNING id INTO v_payment_id;

      -- the physical drawer: balance_after and the transaction number come from triggers,
      -- and the register row is locked there, so two invoices cannot race on the same drawer
      INSERT INTO public.cash_transactions (
        register_id, transaction_type, amount, reference_type, reference_id, description, created_by, tenant_id
      ) VALUES (
        v_register, 'income', v_paid, 'payment', v_payment_id,
        'تحصيل نقدي — فاتورة ' || COALESCE(v_inv_number, v_id::text), auth.uid(), v_tenant
      );
    END IF;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE(v_status, status),
      payment_method  = COALESCE((p_header->>'payment_method')::payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      payment_status  = CASE
                          WHEN COALESCE(paid_amount, 0) <= 0 THEN 'pending'::payment_status
                          WHEN COALESCE(paid_amount, 0) >= COALESCE((p_header->>'total_amount')::numeric, total_amount)
                            THEN 'paid'::payment_status
                          ELSE 'partial'::payment_status
                        END,
      due_date        = COALESCE(NULLIF(p_header->>'due_date','')::date, due_date),
      notes           = COALESCE(NULLIF(p_header->>'notes',''), notes),
      updated_at      = now()
    WHERE id = p_id AND tenant_id = v_tenant
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Invoice not found or access denied';
    END IF;

    DELETE FROM public.invoice_items WHERE invoice_id = v_id;
  END IF;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    INSERT INTO public.invoice_items (
      invoice_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    SELECT
      v_id,
      (it->>'product_id')::uuid,
      NULLIF(it->>'variant_id','')::uuid,
      COALESCE((it->>'quantity')::int, 1),
      COALESCE((it->>'unit_price')::numeric, 0),
      COALESCE((it->>'discount_percentage')::numeric, 0),
      COALESCE((it->>'total_price')::numeric, 0),
      NULLIF(it->>'notes',''),
      v_tenant
    FROM jsonb_array_elements(p_items) it;
  END IF;

  RETURN v_id;
END $function$;

-- get_dashboard_overview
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

  SELECT customers_count, products_count, invoices_count, quotations_count
    INTO v_customers, v_products, v_invoices, v_quotations
  FROM public.mv_dashboard_counts WHERE tenant_id = v_tenant;

  IF v_customers IS NULL THEN
    SELECT COUNT(*) INTO v_customers FROM customers WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_products  FROM products  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_invoices  FROM invoices  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_quotations FROM quotations WHERE tenant_id = v_tenant;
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

  SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0) INTO v_gross_margin_value
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN products p ON p.id = ii.product_id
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

-- get_unpaid_invoices_summary
CREATE OR REPLACE FUNCTION public.get_unpaid_invoices_summary()
 RETURNS TABLE(total_unpaid numeric, invoice_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT
    COALESCE(SUM(total_amount - COALESCE(paid_amount, 0)), 0)::numeric,
    COUNT(*)::bigint
  FROM public.invoices
  WHERE payment_status <> 'paid'
    AND tenant_id = public.get_current_tenant()
    AND public.is_approved_invoice(status, approval_status);
$function$;

-- get_customer_financial_summary
CREATE OR REPLACE FUNCTION public.get_customer_financial_summary(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _total_credit_notes numeric;
  _invoice_count integer;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _invoice_count
  FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status);

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM payments WHERE customer_id = _customer_id;

  -- Total credit notes
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_credit_notes
  FROM credit_notes WHERE customer_id = _customer_id AND status != 'cancelled';

  -- DSO: Average days between due_date and last payment date for paid invoices
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_credit_notes', _total_credit_notes,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'invoice_count', _invoice_count,
    'avg_invoice_value', CASE WHEN _invoice_count > 0 THEN ROUND((_total_purchases / _invoice_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso,
    'clv', _total_purchases - _total_credit_notes
  ) INTO _result;

  RETURN _result;
END;
$function$;

-- get_customer_aging
CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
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
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp)))::integer AS days,
      (i.total_amount - COALESCE(i.paid_amount, 0)) AS outstanding
    FROM invoices i
    WHERE i.customer_id = _customer_id
      AND i.payment_status IN ('pending', 'partial')
      AND public.is_approved_invoice(status, approval_status)
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

-- get_customer_health_score
CREATE OR REPLACE FUNCTION public.get_customer_health_score(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _payment_terms_days integer;
  _total_invoiced numeric;
  _total_paid numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _total_outstanding numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get customer basics
  SELECT credit_limit, current_balance, COALESCE(payment_terms_days, 30)
  INTO _credit_limit, _current_balance, _payment_terms_days
  FROM customers WHERE id = _customer_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Customer not found');
  END IF;

  -- Total invoiced & paid
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_invoiced FROM invoices WHERE customer_id = _customer_id;
  SELECT COALESCE(SUM(amount), 0) INTO _total_paid FROM payments WHERE customer_id = _customer_id;
  _total_outstanding := _total_invoiced - _total_paid;

  -- Credit usage score (30% weight)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بوقف البيع الآجل');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    -- No credit limit set
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30% weight)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND public.is_approved_invoice(status, approval_status)
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  IF _dso IS NOT NULL THEN
    IF _dso > _payment_terms_days * 2 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط السداد ضعف المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'تأخر في السداد عن المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days * 0.5 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (40% weight) - ratio of 90+ day debt
  SELECT COALESCE(SUM(i.total_amount - COALESCE(i.paid_amount, 0)), 0)
  INTO _overdue_90_amount
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status IN ('pending', 'partial')
    AND public.is_approved_invoice(status, approval_status)
    AND EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp))) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من الديون متأخرة +90 يوم — يُنصح بالتحويل لنقدي فقط');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'ديون متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Weighted final score
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.4));

  -- Grade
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
    'dso', _dso,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;
