-- 20261231000000_functions_reconcile_published.sql
-- مصالحة دوال: نقل نسخ المنشورة إلى الريبو كميجريشن تقدّمي (مش رجوع لنسخة أقدم).
-- كل تعريف هنا منقول بالحرف من pg_get_functiondef على المنشورة.
-- العدد: 39 دالة.
--
-- انحرافان معلنان عن نص المنشورة بالحرف (الباقي حرفي):
--   ١) approve_invoice_posted(uuid): سطر journal_date = invoice_date من تعريف main
--      (hdate_a). نسخة المنشورة بتحسب القيد بتاريخ الاعتماد، وده يرجّع إصلاح main.
--   ٢) _has_posted_journal(text,uuid,uuid): الـDEFAULT على _tenant_id متشال في
--      20261231000100 — انظر التعليق في scripts/parity/build_published_only.py
--      (النداء الثنائي بيبقى ملتبسًا بين توقيعين).
--
-- save_invoice_with_items: الجسم المنقول مبني على جسم المنشورة
-- md5=3b0d0a3081a769ddefa80838bdaa6eb9 len=11567 (docs/measurements/PUBLISHED_FUNCTIONS.sql)،
-- مش على نسخة main — الفرق بينهم هو التعديلات اللي نزلت على المنشورة بعد تصدير 30 ديسمبر.

-- ===== private.doc_state(text,uuid) =====
CREATE OR REPLACE FUNCTION private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$

DECLARE
  v_caller uuid := auth.uid();
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RAISE EXCEPTION 'DOC_STATE_UNKNOWN_PARENT_TABLE: %', _parent USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT status::text, tenant_id FROM public.%I WHERE id = $1', _parent)
    INTO _status, _tenant USING _id;
  IF _status IS NULL THEN
    RAISE EXCEPTION 'DOC_STATE_PARENT_NOT_FOUND: % %', _parent, _id USING ERRCODE = '23503';
  END IF;
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة
  IF v_caller IS NOT NULL
     AND _tenant IS NOT NULL
     AND _tenant IS DISTINCT FROM public.get_current_tenant()
     AND NOT public.is_platform_admin(v_caller) THEN
    RAISE EXCEPTION 'DOC_STATE_TENANT_FORBIDDEN: المستند % مش تابع لشركة المنادي', _id
      USING ERRCODE = '42501';
  END IF;
END 
$function$;

-- ===== private.money_field_real(text) =====
CREATE OR REPLACE FUNCTION private.money_field_real(_section text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE _section
    WHEN 'invoices' THEN ARRAY['subtotal','discount_amount','tax_amount','total_amount','paid_amount']
    WHEN 'customers' THEN ARRAY[
      'total_purchases','total_payments','total_outstanding','avg_invoice_value',
      'total_credit_notes','clv','overdue_90','debit','credit','running_balance',
      'balance_before','balance_after',
      'bucket_0_30.amount','bucket_31_60.amount','bucket_61_90.amount','bucket_90_plus.amount',
      'monthly_data.invoice_total','monthly_data.payment_total',
      'top_products.total_revenue','top_products.total_quantity',
      'credit_limit','current_balance','opening_balance','total_purchases_cached']
    WHEN 'dashboard' THEN ARRAY[
      'today_revenue','mtd_revenue','outstanding_ar','overdue_ar','cash_balance',
      'gross_margin_value','gross_margin_pct','dso_days','monthly_sales.sales']
    WHEN 'suppliers' THEN ARRAY['money']
    ELSE ARRAY[]::text[]
  END $function$;

-- ===== private.state_log_trg() =====
CREATE OR REPLACE FUNCTION private.state_log_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _prot text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id','subtotal','total_amount',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _state text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _o jsonb := CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END;
  _n jsonb := CASE WHEN TG_OP IN ('UPDATE','INSERT') THEN to_jsonb(NEW) END;
  _ref jsonb := COALESCE(_o, _n);
  _id uuid := (COALESCE(_o, _n)->>'id')::uuid;
  _st text := COALESCE(_o, _n)->>'status';
  _changed text[] := '{}';
  _c text; _locked boolean := false; _writer text; _verdict text; _ov jsonb := '{}'; _nv jsonb := '{}';
BEGIN
  BEGIN
    _writer := NULLIF(current_setting('app.writer', true), '');
    IF TG_OP = 'UPDATE' THEN
      FOREACH _c IN ARRAY _prot LOOP
        IF _o ? _c AND (_o->_c) IS DISTINCT FROM (_n->_c) THEN
          _changed := _changed || _c; _ov := _ov || jsonb_build_object(_c, _o->_c); _nv := _nv || jsonb_build_object(_c, _n->_c);
        END IF;
      END LOOP;
      IF cardinality(_changed) = 0 THEN RETURN NULL; END IF;
    END IF;

    _locked := CASE TG_TABLE_NAME
      WHEN 'invoices'          THEN _st = 'completed' OR private.has_posted_journal('invoice', _id)
      WHEN 'purchase_invoices' THEN _st IN ('posted','paid')
      WHEN 'goods_receipts'    THEN _st = 'posted'
      WHEN 'delivery_notes'    THEN _st IN ('in_transit','delivered')
      WHEN 'sales_orders'      THEN _st = 'completed'
      WHEN 'purchase_orders'   THEN _st = 'completed'
      WHEN 'quotations'        THEN _st = 'completed'
      WHEN 'quotes'            THEN _st = 'converted'
      ELSE false END;

    IF TG_OP = 'INSERT' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF COALESCE(_n->>'status','draft') NOT IN ('draft','pending')
         OR COALESCE((_n->>'paid_amount')::numeric,0) <> 0
         OR COALESCE(_n->>'payment_status','pending') <> 'pending' THEN _verdict := 'would_reject_insert';
      ELSE RETURN NULL; END IF;
      _nv := jsonb_build_object('status',_n->'status','payment_status',_n->'payment_status','paid_amount',_n->'paid_amount','created_by',_n->'created_by');
    ELSIF TG_OP = 'DELETE' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSE RETURN NULL; END IF;
      _ov := jsonb_build_object('status', _o->'status');
    ELSE
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSIF _changed && _state THEN _verdict := 'would_reject_unflagged';
      ELSE _verdict := 'allow'; END IF;
    END IF;

    PERFORM private.state_log_write(TG_TABLE_NAME, TG_OP, _id, NULLIF(_ref->>'tenant_id','')::uuid, _changed, _ov, _nv,
      auth.uid(), coalesce(nullif(current_setting('role', true), 'none'), current_user)::text, COALESCE(NULLIF(current_setting('request.jwt.claim.role', true),''), NULLIF(current_setting('request.jwt.claims', true),'')::jsonb->>'role'), _writer, _locked, _verdict);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'state_log_trg failed (ignored, log-only): %', SQLERRM;
  END;
  RETURN NULL;
END $function$;

-- ===== approve_invoice_posted(uuid) =====
CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  PERFORM set_config('app.writer', 'approve_invoice_posted', true);

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status, i.total_amount, i.invoice_date
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_invoice_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_permission_item('invoices.approve') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
      USING ERRCODE = '42501';
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.approval_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح pending فقط', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('invoice', _invoice_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للفاتورة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  -- H08/2.5: سلسلة الموافقات — تُفعّل فقط لو فيه سلسلة مضبوطة للفاتورة بالمبلغ ده
  IF public.needs_approval('invoice', COALESCE(v_inv.total_amount, 0)) THEN
    IF NOT public.nz_approval_chain_satisfied('invoice', _invoice_id) THEN
      RAISE EXCEPTION 'APPROVAL_CHAIN_PENDING: سلسلة الموافقات لم تكتمل لهذه الفاتورة'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- H08/4.19: فصل المهام — تُفعّل فقط لو فيه قاعدة فعّالة في sod_rules
  IF (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'violated')::boolean THEN
    RAISE EXCEPTION 'SOD_VIOLATION: %',
      (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'message')
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = auth.uid(),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  v_journal := public.post_document_atomic(
    'invoice.approved',
    'invoice',
    _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
      -- (مراجعة #100، البند ١) تاريخ المستند مش تاريخ الاعتماد: post_document_atomic
      -- بتاخد CURRENT_DATE لما journal_date متتبعتش، وده اللي كوّم إيراد ست شهور في
      -- 2026-12-26. السطر ده من تعريف main (20261228194500_hdate_a_invoice_date)،
      -- ومنسوخ هنا بالقصد: نسخة المنشورة أقدم في النقطة دي، والمصالحة بترجّعها.
      'journal_date', v_inv.invoice_date,
      'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv.invoice_number, _invoice_id::text)
                     || ' - ' || COALESCE((SELECT c.name FROM public.customers c
                                              JOIN public.invoices i ON i.customer_id = c.id
                                             WHERE i.id = _invoice_id), 'عميل'),
      'lines', (
        SELECT jsonb_build_array(
                 jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),           'memo', 'ذمم العملاء — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal, 0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),             'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0),        'memo', 'خصم مسموح به — ' || i.invoice_number)
               )
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;

-- ===== cancel_credit_note(uuid) =====
CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_item record;
  v_wh uuid;
  v_journal_result jsonb;
BEGIN
  PERFORM set_config('app.writer', 'cancel_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
  WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Already cancelled'; END IF;

  BEGIN
    IF v_cn.status = 'confirmed' THEN
      SELECT id INTO v_wh FROM public.warehouses
      WHERE tenant_id = v_tenant AND is_active = true ORDER BY created_at ASC LIMIT 1;

      IF v_wh IS NOT NULL THEN
        FOR v_item IN SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id LOOP
          UPDATE public.product_stock
          SET quantity = GREATEST(0, quantity - v_item.quantity::int), updated_at = now()
          WHERE product_id = v_item.product_id
            AND warehouse_id = v_wh
            AND tenant_id = v_tenant
            AND COALESCE(variant_id::text, '') = COALESCE(v_item.variant_id::text, '');

          INSERT INTO public.stock_movements (
            product_id, variant_id, from_warehouse_id, movement_type, quantity,
            reference_type, reference_id, tenant_id, created_by, notes
          ) VALUES (
            v_item.product_id, v_item.variant_id, v_wh, 'out', v_item.quantity::int,
            'credit_note_cancel', p_credit_note_id, v_tenant, v_user,
            'Reverse of cancelled credit note'
          );
        END LOOP;
      END IF;

      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
      IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
        RAISE EXCEPTION 'REVERSAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
      END IF;
    END IF;

    UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
    WHERE id = p_credit_note_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'cancel_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CANCEL_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;
$function$;

-- ===== confirm_credit_note(uuid) =====
CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_items_total numeric;
  v_validation jsonb;
  v_journal_result jsonb;
  v_stock_result jsonb;
  v_remaining numeric;
BEGIN
  PERFORM set_config('app.writer', 'confirm_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
    WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'confirmed' THEN RAISE EXCEPTION 'Already confirmed'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot confirm cancelled note'; END IF;

  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  -- تغيير الحزمة (أ): الحالة والمخزون والقيد معاملة فرعية واحدة.
  BEGIN
    UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
     WHERE id = p_credit_note_id;

    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_stock_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'STOCK_REVERSAL_FAILED: %', v_stock_result::text USING ERRCODE = 'P0001';
    END IF;

    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'JOURNAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- سطر الفشل بره المعاملة الفرعية (اللي اترجعت)، وبلا EXCEPTION حوالين الكتابة نفسها
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'confirm_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CONFIRM_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE,
      'stock', v_stock_result, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$;

-- ===== create_journal_for_delivery_note(uuid) =====
CREATE OR REPLACE FUNCTION public.create_journal_for_delivery_note(_delivery_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  IF v_caller IS NOT NULL THEN
    SELECT dn.tenant_id INTO v_doc_tenant
      FROM public.delivery_notes dn
     WHERE dn.id = _delivery_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: delivery_note % مش تابع لشركة المنادي', _delivery_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'delivery_note' AND source_id = _delivery_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, delivery_number, delivery_date, posted_by, status
  INTO _dn FROM public.delivery_notes WHERE id = _delivery_id;
  IF _dn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_found');
  END IF;
  IF _dn.status <> 'delivered' THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_posted');
  END IF;

  SELECT COALESCE(SUM(dni.delivered_qty * COALESCE(p.cost_price, 0)), 0)::numeric(18,2)
  INTO _total_cost
  FROM public.delivery_note_items dni
  LEFT JOIN public.products p ON p.id = dni.product_id
  WHERE dni.delivery_id = _delivery_id;

  -- تغيير الحزمة (أ): تكلفة صفر مش «نجاح متخطّى» — هي مستند بضاعة خرج بلا تكلفة مبيعات.
  IF _total_cost <= 0 THEN
    -- تعليق بسبب «أساس التكلفة غير مؤكد» — وصف للحالة، مش حكم على البيانات.
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'delivery_id', _delivery_id,
        'total_cost', _total_cost,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد — مش إن الصفر غلط',
        'gap', 'المخطط مبيعرفش يفرّق بين «تكلفة مش محددة» و«صفر صحيح موثق»: products.cost_price افتراضي 0 ومفيش حقل توثيق.',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي — أيهم أول',
        'hint', 'حدّد products.cost_price لكل صنف قبل الترحيل.'));
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _dn.tenant_id
     AND _dn.delivery_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_dn.tenant_id, _period_id, _dn.delivery_date,
          'تسليم بضاعة: ' || _dn.delivery_number,
          'delivery_note', _delivery_id, _dn.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS — ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out — ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END
$function$;

-- ===== create_journal_for_goods_receipt(uuid) =====
CREATE OR REPLACE FUNCTION public.create_journal_for_goods_receipt(_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.goods_receipts gr
     WHERE gr.id = _receipt_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: goods_receipt % مش تابع لشركة المنادي', _receipt_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'goods_receipt' AND source_id = _receipt_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, receipt_number, received_date, posted_by
  INTO _gr FROM public.goods_receipts WHERE id = _receipt_id AND status = 'posted';
  IF _gr.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'receipt_not_posted');
  END IF;

  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
  INTO _total FROM public.goods_receipt_items WHERE receipt_id = _receipt_id;

  -- تغيير الحزمة (أ): قيمة صفر مش نجاح
  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'receipt_id', _receipt_id,
        'total', _total,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد — مش إن الصفر غلط',
        'gap', 'نفس فجوة التسليم: goods_receipt_items.unit_cost مالوش حقل توثيق بيفرّق «مش محدد» عن «صفر موثق».',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي — أيهم أول',
        'hint', 'حدّد unit_cost في بنود الاستلام قبل الترحيل.'));
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _gr.tenant_id
     AND _gr.received_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_gr.tenant_id, _period_id, _gr.received_date,
          'استلام بضاعة: ' || _gr.receipt_number,
          'goods_receipt', _receipt_id, _gr.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in — ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing — ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END
$function$;

-- ===== ensure_credit_note_posting_accounts() =====
CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

-- ===== ensure_logistics_posting_accounts() =====
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',             '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::public.account_type, _normal::public.balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;

-- ===== get_ar_aging_mv() =====
CREATE OR REPLACE FUNCTION public.get_ar_aging_mv()
 RETURNS SETOF extensions.mv_ar_aging
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return query select * from public._money_impl_get_ar_aging_mv();
end; $function$;

-- ===== get_current_tenant() =====
CREATE OR REPLACE FUNCTION public.get_current_tenant()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tenant uuid;
begin
  if auth.uid() is not null and not public.is_active_member(auth.uid()) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  -- anonymous requests keep the previous behaviour: no context, no rows, no error
  if auth.uid() is null then
    return null;
  end if;

  select ut.tenant_id into v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true
  limit 1;

  if v_tenant is null then
    raise exception 'NO_TENANT_CONTEXT' using errcode = '42501',
      hint = 'لا توجد عضوية شركة لهذا الحساب.';
  end if;

  return v_tenant;
end
$function$;

-- ===== get_customer_balance_at(uuid,timestamp with time zone) =====
CREATE OR REPLACE FUNCTION public.get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_balance_at(_customer_id, _at);
end; $function$;

-- ===== get_customer_stats() =====
CREATE OR REPLACE FUNCTION public.get_customer_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_stats();
end; $function$;

-- ===== get_dashboard_overview() =====
CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_can boolean;
  v_payload jsonb;
BEGIN
  -- NAZRA-MONEY-GATE:v1
  -- اللوحة مش بترفض: مين مالوش سماح على مبالغ اللوحة بياخد الأعداد بس.
  -- الرفض الصريح (M-01 / M-02 / تعارض الأدوار) لسه بيرمي من can_view_money قبل أي قراءة.
  v_can := private.can_view_money('dashboard');
  v_payload := public._money_impl_get_dashboard_overview();
  IF v_can THEN
    RETURN v_payload;
  END IF;
  -- بلا سماح: الرد بيتبني من قايمة سماح صريحة (allowlist) للحقول الآمنة.
  -- أي مفتاح جديد يدخل رد الدالة الداخلية في المستقبل بيتحجب تلقائيًا لحد ما
  -- يتضاف للقايمة دي — مش العكس.
  -- مفتاح في الرد مش في القايمة ومش معروف كمفتاح مبلغ: بيتحجب (فشل مغلق) وبيبان
  -- في اللوج بدل ما يختفي ساكت.
  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(v_payload) AS k
    WHERE k NOT IN ('customers_count','products_count','invoices_count','quotations_count',
                    'current_period_invoices','previous_period_invoices','pending_approvals','error',
                    'tenant','integrity')
      AND NOT EXISTS (
        SELECT 1 FROM unnest(private.money_field_real('dashboard')) AS r
        WHERE r = k OR r LIKE k || '.%')
  ) THEN
    RAISE NOTICE 'GATE_DASHBOARD_UNKNOWN_KEY: مفتاح/مفاتيح في رد اللوحة مش في القايمة الصريحة ومش معروفة كمفتاح مبلغ — اتحجبت، راجعها قبل ما تتضاف';
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'customers_count',          v_payload->'customers_count',
    'products_count',           v_payload->'products_count',
    'invoices_count',           v_payload->'invoices_count',
    'quotations_count',         v_payload->'quotations_count',
    'current_period_invoices',  v_payload->'current_period_invoices',
    'previous_period_invoices', v_payload->'previous_period_invoices',
    'pending_approvals',        v_payload->'pending_approvals',
    'tenant',                   v_payload->'tenant',
    'integrity',                v_payload->'integrity',
    'error',                    v_payload->'error'
  )) || jsonb_build_object('money_restricted', true);
END; $function$;

-- ===== get_supplier_aging(uuid) =====
CREATE OR REPLACE FUNCTION public.get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_aging(_supplier_id);
end; $function$;

-- ===== get_supplier_chart_data(uuid) =====
CREATE OR REPLACE FUNCTION public.get_supplier_chart_data(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_chart_data(_supplier_id);
end; $function$;

-- ===== get_supplier_financial_summary(uuid) =====
CREATE OR REPLACE FUNCTION public.get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_financial_summary(_supplier_id);
end; $function$;

-- ===== get_supplier_health_score(uuid) =====
CREATE OR REPLACE FUNCTION public.get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_health_score(_supplier_id);
end; $function$;

-- ===== get_supplier_statement(uuid,date,date) =====
CREATE OR REPLACE FUNCTION public.get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return query
    select s.entry_date, s.entry_type, s.reference, s.debit, s.credit, s.running_balance, s.status
      from public._money_impl_get_supplier_statement(_supplier_id, _date_from, _date_to) s;
end; $function$;

-- ===== get_user_limits(uuid) =====
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_suspended timestamptz;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- Guard, explicit and in this order:
  --   (a) server path: the request carries the service role -> the caller picks the target user;
  --   (b) no session at all -> AUTH_REQUIRED, refused outright (not "anonymous, so allow");
  --   (c) signed-in caller -> admin only, and the tenant must be known.
  -- A ceiling read takes a user id, so it is an admin read: a normal account cannot ask for
  -- anyone's ceilings, its own included. A user's own row stays reachable through the table's
  -- RLS policy (ulo_select_self_or_admin) if a "my ceilings" view is ever built.
  -- current_user is NOT usable for (a): inside a security definer function it is the function
  -- owner, not the caller, so the check would always answer "owner".
  if public.ulim_is_service_call() then
    v_tenant := public.get_current_tenant();
  else
    if v_actor is null then
      raise exception 'AUTH_REQUIRED' using errcode = '42501';
    end if;
    if not public.has_role(v_actor, 'admin'::public.app_role) then
      raise exception 'PERMISSION_DENIED' using errcode = '42501';
    end if;
    v_tenant := public.get_current_tenant();
    if v_tenant is null then
      raise exception 'NO_TENANT' using errcode = '42501';
    end if;
  end if;

  -- No tenant, no answer. A call with no user identity (a service-key call with no subject) has no
  -- tenant to read against, and the filter on the three reads below used to be dropped for it, so it
  -- returned whichever row for this user came back first -- possibly another tenant's (measured: a
  -- service call read 100, the other tenant's row, while the row that applied was 2000). Refused.
  if v_tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; a server call has to carry the user identity it reads for',
      _user_id using errcode = '22023';
  end if;

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = v_tenant
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and tenant_id = v_tenant
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into v_o_inv, v_o_cred, v_o_disc, v_suspended
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = v_tenant
  limit 1;
  -- a kept-but-cleared row (all three NULL) is not an override
  v_has := found and (v_o_inv is not null or v_o_cred is not null or v_o_disc is not null);

  -- the same function the checker uses, so what is shown is what is enforced
  v_eff_inv  := public.ulim_effective(v_o_inv,  v_role_inv);
  v_eff_cred := public.ulim_effective(v_o_cred, v_role_cred);
  v_eff_disc := public.ulim_effective(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'suspended', v_suspended is not null,
    -- blocked is the effective ceiling being 0, from either side: an override of 0 and a role
    -- ceiling of 0 both block every value above zero
    -- to check_financial_limit, and a kept-but-cleared row inherits (state 'limited'/'unlimited',
    -- never 'blocked').
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,
                                  'state', public.ulim_state(v_o_inv,  v_role_inv),
                                  'blocked', public.ulim_state(v_o_inv,  v_role_inv) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_inv,  v_role_inv) = 'unlimited'),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred,
                                  'state', public.ulim_state(v_o_cred, v_role_cred),
                                  'blocked', public.ulim_state(v_o_cred, v_role_cred) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_cred, v_role_cred) = 'unlimited'),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc,
                                  'state', public.ulim_state(v_o_disc, v_role_disc),
                                  'blocked', public.ulim_state(v_o_disc, v_role_disc) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_disc, v_role_disc) = 'unlimited')
  );
end;
$function$;

-- ===== is_tenant_member(uuid,uuid) =====
CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare
      v_caller uuid := auth.uid();
    begin
      if v_caller is not null
         and _user_id is distinct from v_caller
         and _tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(v_caller) then
        raise exception 'TENANT_MEMBERSHIP_QUERY_FORBIDDEN: الاستعلام عن عضوية مستخدم في شركة تانية'
          using errcode = '42501';
      end if;

      return exists (
        select 1 from public.user_tenants
        where user_id = _user_id and tenant_id = _tenant_id
      );
    end;
    $function$;

-- ===== nz_dispatch_events(integer) =====
CREATE OR REPLACE FUNCTION public.nz_dispatch_events(_batch integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _ev record;
  _ok int := 0;
  _fail int := 0;
  _res jsonb;
  _admin record;
begin
  for _ev in select * from public.claim_pending_events(_batch) loop
    begin
      if _ev.event_type = 'invoice.approved' then
        _res := public.create_journal_for_invoice(_ev.aggregate_id);
        -- notify only when this event actually posted something: a replayed backlog event returns
        -- skipped/journal_exists, and a two-day-old "invoice approved" notification is noise.
        if coalesce((_res->>'skipped')::boolean, false) = false
           and _ev.created_at > now() - interval '1 hour' then
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'فاتورة معتمدة',
                 'الفاتورة ' || coalesce(_ev.payload->>'invoice_number','') || ' اعتُمدت',
                 'success', '/invoices/' || _ev.aggregate_id::text
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'payment.received' then
        _res := public.create_journal_for_payment(_ev.aggregate_id);

      elsif _ev.event_type = 'expense.approved' then
        _res := public.create_journal_for_expense(_ev.aggregate_id);
        if coalesce((_res->>'skipped')::boolean, false) = false
           and _ev.created_at > now() - interval '1 hour' then
          insert into public.notifications (tenant_id, user_id, title, message, type)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'مصروف معتمد',
                 'المصروف ' || coalesce(_ev.payload->>'expense_number','') || ' اعتُمد',
                 'info'
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'customer.credit_exceeded' then
        if _ev.created_at > now() - interval '1 hour' then
          for _admin in
            select ur.user_id from public.user_roles ur
             where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
          loop
            insert into public.notifications (tenant_id, user_id, title, message, type, link)
            values (_ev.tenant_id, _admin.user_id, 'تجاوز حد الائتمان',
                    'العميل تجاوز حد الائتمان المسموح', 'warning', '/customers');
          end loop;
        end if;
        _res := jsonb_build_object('success', true);

      elsif _ev.event_type = 'stock.depleted' then
        if _ev.created_at > now() - interval '1 hour' then
        for _admin in
          select ur.user_id from public.user_roles ur
           where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
        loop
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          values (_ev.tenant_id, _admin.user_id, 'نفاد مخزون',
                  'صنف وصل للحد الأدنى', 'warning', '/products');
        end loop;
        end if;
        _res := jsonb_build_object('success', true);

      else
        _res := jsonb_build_object('success', true, 'skipped', true, 'reason', 'unknown_type');
      end if;

      if _res is not null and (_res->>'success') = 'false' then
        perform public.mark_event_processed(_ev.id, 'failed', coalesce(_res->>'error','unknown'));
        _fail := _fail + 1;
      else
        perform public.mark_event_processed(_ev.id, 'processed');
        _ok := _ok + 1;
      end if;

    exception when others then
      -- one bad event must not kill the batch
      perform public.mark_event_processed(_ev.id, 'failed', sqlerrm);
      _fail := _fail + 1;
    end;
  end loop;

  return jsonb_build_object('processed', _ok, 'failed', _fail, 'at', now());
end;
$function$;

-- ===== prevent_posted_journal_mutation() =====
CREATE OR REPLACE FUNCTION public.prevent_posted_journal_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _d numeric;
  _c numeric;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF COALESCE(OLD.is_posted, false) THEN
      RAISE EXCEPTION 'لا يمكن حذف قيد مرحّل. استخدم قيد عكسي بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF COALESCE(OLD.is_posted, false) THEN
    IF (NEW.journal_date IS DISTINCT FROM OLD.journal_date)
       OR (NEW.fiscal_period_id IS DISTINCT FROM OLD.fiscal_period_id)
       OR (NEW.source_type IS DISTINCT FROM OLD.source_type)
       OR (NEW.source_id IS DISTINCT FROM OLD.source_id)
       OR (NEW.is_posted IS DISTINCT FROM OLD.is_posted)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل قيد مرحّل. الحقول الحساسة محمية.'
        USING ERRCODE = 'check_violation';
    END IF;

    -- المجاميع مش حقل حر: التغيير مسموح فقط لما يكون إعادة حساب مطابقة لمجموع السطور.
    -- المسار الموثّق للتصحيح هو public.nz_recompute_journal_totals (بيلوج).
    IF (NEW.total_debit IS DISTINCT FROM OLD.total_debit)
       OR (NEW.total_credit IS DISTINCT FROM OLD.total_credit)
    THEN
      SELECT COALESCE(SUM(debit_amount), 0), COALESCE(SUM(credit_amount), 0)
        INTO _d, _c
        FROM public.journal_entries
       WHERE journal_id = NEW.id;

      IF COALESCE(NEW.total_debit, 0) IS DISTINCT FROM _d
         OR COALESCE(NEW.total_credit, 0) IS DISTINCT FROM _c THEN
        RAISE EXCEPTION 'JOURNAL_TOTALS_MISMATCH: مجاميع القيد المرحّل لازم تساوي مجموع سطوره — مدين % / % · دائن % / %',
          COALESCE(NEW.total_debit,0), _d, COALESCE(NEW.total_credit,0), _c
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== prevent_posted_payment_mutation() =====
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== refresh_mv_dashboard_counts() =====
CREATE OR REPLACE FUNCTION public.refresh_mv_dashboard_counts()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_dirty boolean;
  v_stale boolean;
begin
  -- الأعداد المخزّنة في الـMV تُقارن بالأعداد الحقيقية؛ التحديث يحدث فقط عند اختلاف.
  select exists (
    select 1 from public.tenants t
    where (select count(*) from public.customers  c where c.tenant_id = t.id) <> coalesce((select m.customers_count  from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.products   p where p.tenant_id = t.id) <> coalesce((select m.products_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.invoices   i where i.tenant_id = t.id) <> coalesce((select m.invoices_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.quotations q where q.tenant_id = t.id) <> coalesce((select m.quotations_count from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
  ) into v_dirty;

  -- شبكة الأمان: آخر تحديث ناجح أقدم من ساعة، أو لا توجد صفوف أصلًا.
  select coalesce(max(m.refreshed_at), 'epoch'::timestamptz) < now() - interval '1 hour'
  into v_stale
  from public.mv_dashboard_counts m;

  if not v_dirty and not v_stale then
    return;
  end if;

  begin
    refresh materialized view concurrently public.mv_dashboard_counts;
  exception when others then
    refresh materialized view public.mv_dashboard_counts;
  end;
end;
$function$;

-- ===== resolve_posting_account(uuid,text) =====
CREATE OR REPLACE FUNCTION public.resolve_posting_account(_tenant_id uuid, _posting_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _acct uuid;
begin
  select account_id into _acct
    from public.posting_account_map
   where tenant_id = _tenant_id
     and posting_key = _posting_key
   limit 1;

  if _acct is null then
    raise exception 'POSTING_ACCOUNT_MISSING: key % is not mapped for tenant %', _posting_key, _tenant_id
      using errcode = 'P0001',
            hint = 'add the row to posting_account_map for this tenant; never post to a null account';
  end if;

  return _acct;
end;
$function$;

-- ===== reverse_journal_for_credit_note(uuid) =====
CREATE OR REPLACE FUNCTION public.reverse_journal_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _orig RECORD;
  _new_journal uuid;
  _entry RECORD;
  _line int := 1;
  _period_id uuid;
  _cn RECORD;
  _jdate date;
  _closed uuid;
BEGIN
  PERFORM set_config('app.writer', 'reverse_journal_for_credit_note', true);

  SELECT * INTO _orig FROM public.journals
  WHERE source_type = 'credit_note' AND source_id = _credit_note_id
  ORDER BY created_at DESC LIMIT 1;

  IF _orig.id IS NULL THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'no_journal_to_reverse');
  END IF;

  -- تاريخ القيد = تاريخ الإشعار (أو تاريخ اليوم لو الإشعار مالوش تاريخ صالح)،
  -- والفترة بتتحدد من التاريخ ده — مش «آخر فترة مفتوحة».
  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  _jdate := COALESCE(_cn.created_at::date, CURRENT_DATE);

  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id IS NOT DISTINCT FROM _orig.tenant_id
     AND _jdate BETWEEN start_date AND end_date
     AND is_closed = false
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _closed FROM public.fiscal_periods
     WHERE tenant_id IS NOT DISTINCT FROM _orig.tenant_id
       AND _jdate BETWEEN start_date AND end_date
     ORDER BY start_date DESC LIMIT 1;
    IF _closed IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'PERIOD_CLOSED',
        'message', 'الفترة المالية المغطية لتاريخ القيد ' || _jdate || ' مقفولة — لازم تُفتح قبل عكس القيد',
        'journal_date', _jdate, 'fiscal_period_id', _closed);
    END IF;
    RETURN jsonb_build_object('success', false, 'error', 'NO_FISCAL_PERIOD',
      'message', 'مفيش فترة مالية مغطية لتاريخ القيد ' || _jdate,
      'journal_date', _jdate);
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted, posted_at)
  VALUES (_orig.tenant_id, _period_id, _jdate,
          'عكس قيد مرتجع ملغي: ' || COALESCE(_orig.description, ''),
          'credit_note_reversal', _credit_note_id, auth.uid(), true, now())
  RETURNING id INTO _new_journal;

  FOR _entry IN
    SELECT account_id, debit_amount, credit_amount, memo
    FROM public.journal_entries WHERE journal_id = _orig.id ORDER BY line_number
  LOOP
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_orig.tenant_id, _new_journal, _entry.account_id, _line,
            _entry.credit_amount, _entry.debit_amount,
            'عكس: ' || COALESCE(_entry.memo, ''));
    _line := _line + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'reversal_journal_id', _new_journal,
    'journal_date', _jdate, 'fiscal_period_id', _period_id);
END;
$function$;

-- ===== reverse_stock_for_credit_note(uuid) =====
CREATE OR REPLACE FUNCTION public.reverse_stock_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cn RECORD;
  _item RECORD;
  _wh uuid;
  _count int := 0;
  _qty int;
  _mv uuid;
BEGIN
  PERFORM set_config('app.writer', 'reverse_stock_for_credit_note', true);

  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  IF _cn.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  -- تغيير الحزمة (أ): حد الشركة. لو فيه هوية مستخدم لازم تطابق شركة الإشعار.
  IF auth.uid() IS NOT NULL AND _cn.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: credit_note % مش تابع لشركة المنادي', _credit_note_id
      USING ERRCODE = '42501';
  END IF;

  SELECT id INTO _wh FROM public.warehouses
  WHERE tenant_id = _cn.tenant_id AND is_active = true
  ORDER BY created_at ASC LIMIT 1;

  IF _wh IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_warehouse_for_tenant');
  END IF;

  FOR _item IN
    SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = _credit_note_id
  LOOP
    _qty := _item.quantity::int;
    -- تغيير الحزمة (أ): كمية غير صالحة مش بتتخطّى بصمت
    IF _qty IS NULL OR _qty <= 0 THEN
      RETURN jsonb_build_object('success', false, 'error', 'INVALID_QUANTITY',
        'product_id', _item.product_id, 'quantity', _item.quantity);
    END IF;

    INSERT INTO public.product_stock (product_id, variant_id, warehouse_id, quantity, tenant_id)
    VALUES (_item.product_id, _item.variant_id, _wh, _qty, _cn.tenant_id)
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

    -- تغيير الحزمة (أ): مفيش EXCEPTION WHEN OTHERS حوالين الحركة. الكمية والحركة مع بعض أو ولا حاجة.
    INSERT INTO public.stock_movements (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES (_cn.tenant_id, _item.product_id, _item.variant_id, _wh, 'in', _qty, 'credit_note', _credit_note_id,
            'مرتجع رقم: ' || _cn.credit_note_number, auth.uid())
    RETURNING id INTO _mv;

    IF _mv IS NULL THEN
      RAISE EXCEPTION 'MOVEMENT_NOT_RECORDED: حركة المخزون مااتسجلتش للمنتج %', _item.product_id
        USING ERRCODE = 'P0001';
    END IF;

    _count := _count + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'items_returned', _count, 'warehouse_id', _wh);
END;
$function$;

-- ===== save_invoice_with_items(uuid,jsonb,jsonb) =====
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
  -- v_pay_status is no longer used: payment_status is not written by this function any more.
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
       AND (p_header->>'payment_method')::public.payment_method IS DISTINCT FROM v_stored_method THEN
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
  v_status := CASE WHEN p_header->>'status' IN ('draft','pending') THEN (p_header->>'status')::public.document_status ELSE NULL END;
  PERFORM private.enforce_field('save_invoice_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','payment_status', p_header->>'payment_status', COALESCE((SELECT payment_status::text FROM public.invoices WHERE id=p_id),'pending'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','paid_amount', p_header->>'paid_amount', COALESCE((SELECT paid_amount::text FROM public.invoices WHERE id=p_id),'0'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','created_by', NULLIF(p_header->>'created_by',''), COALESCE((SELECT created_by::text FROM public.invoices WHERE id=p_id), auth.uid()::text), v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_invoice_with_items', p_header, p_items, v_tenant, p_id);

  IF p_id IS NULL THEN
    v_method   := COALESCE((p_header->>'payment_method')::public.payment_method, 'cash'::public.payment_method);
    v_total    := COALESCE((p_header->>'total_amount')::numeric, 0);
    v_customer := (p_header->>'customer_id')::uuid;
    -- cash is collected at the counter: the invoice is created already paid and the
    -- receipt row is written in the same transaction. Full amount only; a partial
    -- cash payment is recorded later from the payments screen.
    IF v_method = 'cash' AND v_total > 0 THEN
      v_paid := v_total;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'draft'::public.document_status),
      -- payment_status is not written here any more: the column keeps its own default ('pending')
      -- and part 7 of the package recomputes the row right after this INSERT.
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant,
      'draft'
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

      -- التحصيل النقدي يمر على نفس مسار الدفعات: الدفعة وقيدها وحركة النقد في نفس
      -- المعاملة (_payment_row_and_journal)، وبس على فاتورة معتمدة. الفاتورة المسودة
      -- مالهاش تحصيل تلقائي: الدفعة على مسودة عيب، مش حالة حدّية.
      IF public.is_approved_invoice(
           (SELECT i.status FROM public.invoices i WHERE i.id = v_id),
           (SELECT i.approval_status FROM public.invoices i WHERE i.id = v_id)) THEN
        v_payment_id := (public._payment_row_and_journal(
          v_tenant, v_id, v_paid, 'cash', CURRENT_DATE, NULL,
          'دفعة تلقائية — فاتورة نقدية', v_register
        )->>'payment_id')::uuid;
      END IF;

          END IF;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE(v_status, status),
      payment_method  = COALESCE((p_header->>'payment_method')::public.payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      -- paid_amount and payment_status are not written here any more: the cash path inserts the
      -- payment row below and trg_sync_invoice_paid_amount recomputes both columns from it.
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

  -- الترحيل المحاسبي في نفس الترانساكشن: فاتورة بدون قيد مرفوضة.
  -- الحسابات بتتحل من posting_account_map بمفاتيح، مش بأرقام مكتوبة هنا.
  -- التكرار ممنوع: post_document_atomic بيرجع القيد الموجود لنفس (المستأجر، المستند، الحدث).
  IF EXISTS (
    SELECT 1 FROM public.invoices i
     WHERE i.id = v_id
       AND public.is_approved_invoice(i.status, i.approval_status)
  ) THEN
    BEGIN
      PERFORM public.post_document_atomic(
        'invoice.approved',
        'invoice',
        v_id,
        jsonb_build_object(
          'tenant_id', v_tenant,
          'journal_date', (SELECT i.created_at::date FROM public.invoices i WHERE i.id = v_id),
          'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv_number, v_id::text),
          'lines', (
            SELECT jsonb_build_array(
                     jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),    'memo', 'ذمم العملاء — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal,0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),      'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0), 'memo', 'خصم مسموح به — ' || i.invoice_number)
                   )
              FROM public.invoices i WHERE i.id = v_id
          )
        )
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'INVOICE_NOT_POSTED: الفاتورة لم تُحفظ — تعذّر ترحيل القيد المحاسبي. % (%)', SQLERRM, SQLSTATE
        USING ERRCODE = 'check_violation';
    END;
  END IF;

  RETURN v_id;
END $function$;

-- ===== save_user_limits(uuid,jsonb) =====
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
  v_suspended timestamptz;
begin
  -- Guard: a write must be attributable to a real signed-in admin, because v_actor is what the
  -- audit_trail rows name. No session -> AUTH_REQUIRED. There is deliberately no service-role
  -- write path here: a server job would leave the audit trail with no human actor. If the server
  -- ever needs to write limits, that is a decision to take first, not a silent branch.
  if v_actor is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  -- Serialise two admins saving the same user. Without this, SELECT ... FOR UPDATE locks nothing
  -- when the row does not exist yet: both transactions insert, and the audit row of the one that
  -- loses says INSERT with before = null over a row that was already there. The audit trail is the
  -- deliverable here, so the row has to be true.
  -- The key is the pair, not a constant: the table name as a namespace, then tenant and user, so two
  -- different users never wait on each other and this cannot collide with another feature's lock.
  -- One lock per save, released at commit.
  perform pg_advisory_xact_lock(
    hashtextextended('user_limit_overrides:' || v_tenant::text || ':' || _user_id::text, 0)
  );

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;
  v_suspended  := case when v_existed then v_old.suspended_at end;

  -- Any key outside the four keys this file's contract documents is refused, not skipped. Until
  -- 2026-12-08 the loop below ignored it silently, so a caller that sent 'invoices' or 'creditLimit'
  -- got a success with nothing written for that key. Refusing is the right behaviour: the caller
  -- learns which key it sent instead of getting a silent no-op.
  -- 'suspended' was left out of this list when the rejection was added on 2026-12-08. That was a bug
  -- of ours, not a design: the contract above documents "suspended", the panel sends it, and the
  -- check refused it, so every save carrying the stop switch raised UNKNOWN_LIMIT_KEY before any
  -- write and the suspended branch below could never run. All four documented keys are allowed here
  -- now; every other key is still refused, and the message still names the key that was sent.
  for v_key in select jsonb_object_keys(_limits) loop
    if v_key not in ('invoice', 'credit', 'discount', 'suspended') then
      raise exception 'UNKNOWN_LIMIT_KEY: % (known: invoice, credit, discount, suspended)', v_key using errcode = '22023';
    end if;
  end loop;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  -- the stop switch: one boolean, one write, and the ceilings are never touched by it
  if _limits ? 'suspended' then
    v_val := _limits -> 'suspended';
    if jsonb_typeof(v_val) = 'null' then
      v_suspended := null;
    elsif jsonb_typeof(v_val) = 'boolean' then
      v_suspended := case when (v_val)::text::boolean then coalesce(v_suspended, now()) else null end;
    else
      raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
    end if;
  end if;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    -- No DELETE. All three NULL already means "inherit every ceiling", so clearing is a value
    -- change on the existing row: the three columns go NULL, cleared_at marks when, and the
    -- change is audited as UPDATE with the columns listed. The unique (tenant_id, user_id) key
    -- keeps this at one row per user, so clearing cannot accumulate rows.
    if not v_existed and v_suspended is not null then
      insert into public.user_limit_overrides (tenant_id, user_id, created_by, suspended_at)
      values (v_tenant, _user_id, v_actor, v_suspended)
      on conflict (tenant_id, user_id) do update
         set suspended_at = excluded.suspended_at,
             updated_at = now()
      returning * into v_new;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
    end if;
    if v_existed then
      update public.user_limit_overrides
         set max_invoice_amount = null,
             max_credit_limit = null,
             max_discount_percentage = null,
             cleared_at = now(),
             suspended_at = v_suspended
       where id = v_old.id
       returning * into v_new;
      if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
        insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
        values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
                (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                  where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
      end if;
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc,
           cleared_at = null,
           suspended_at = v_suspended
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    -- Second belt: the advisory lock above already serialises two admins saving the same user, so
    -- this clause should never fire. It stays so that a write arriving from any other path turns
    -- into an update instead of a 23505.
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by, cleared_at, suspended_at)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor, null, v_suspended)
    on conflict (tenant_id, user_id) do update
       set max_invoice_amount = excluded.max_invoice_amount,
           max_credit_limit = excluded.max_credit_limit,
           max_discount_percentage = excluded.max_discount_percentage,
           cleared_at = null,
           suspended_at = excluded.suspended_at,
           updated_at = now()
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

-- ===== _money_impl_get_ar_aging_mv() =====
CREATE OR REPLACE FUNCTION public._money_impl_get_ar_aging_mv()
 RETURNS SETOF extensions.mv_ar_aging
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_ar_aging WHERE tenant_id = get_current_tenant() ORDER BY total_outstanding DESC;
$function$;

-- ===== _money_impl_get_customer_balance_at(uuid,timestamp with time zone) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.customers c
                  WHERE c.id = _customer_id AND c.tenant_id = public.get_current_tenant()) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  SELECT c.opening_balance
    + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                 WHERE i.customer_id = c.id
                   AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)
                   AND i.created_at <= _at), 0)
    - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                  JOIN public.invoices i ON i.id = p.invoice_id
                 WHERE p.customer_id = c.id
                   AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)
                   AND p.payment_date::timestamptz <= _at), 0)
    - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                 WHERE n.customer_id = c.id AND n.status = 'confirmed'
                   AND n.created_at <= _at), 0)
  INTO v
  FROM public.customers c WHERE c.id = _customer_id;

  RETURN COALESCE(v, 0);
END $function$;

-- ===== _money_impl_get_customer_stats() =====
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_stats()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total', count(*),
    'individuals', count(*) FILTER (WHERE customer_type = 'individual'),
    'companies', count(*) FILTER (WHERE customer_type = 'company'),
    'farms', count(*) FILTER (WHERE customer_type = 'farm'),
    'vip', count(*) FILTER (WHERE vip_level <> 'regular'),
    'active', count(*) FILTER (WHERE is_active),
    'inactive', count(*) FILTER (WHERE NOT is_active),
    'total_balance', COALESCE(sum(current_balance), 0),
    'debtors', count(*) FILTER (WHERE current_balance > 0)
  )
  FROM public.customers
  WHERE tenant_id = get_current_tenant();
$function$;

-- ===== _money_impl_get_supplier_aging(uuid) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_aging(_supplier_id uuid)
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
        SELECT SUM(sp.amount) FROM supplier_payments sp 
        WHERE sp.supplier_id = po.supplier_id
      ) * (po.total_amount / NULLIF((
        SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id
      ), 0)), 0)) AS outstanding
    FROM purchase_orders po
    WHERE po.supplier_id = _supplier_id
      AND po.status NOT IN ('cancelled')
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

-- ===== _money_impl_get_supplier_chart_data(uuid) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_chart_data(_supplier_id uuid)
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
      FROM purchase_orders WHERE supplier_id = _supplier_id
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM supplier_payments WHERE supplier_id = _supplier_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM purchase_orders WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) po ON po.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM supplier_payments WHERE supplier_id = _supplier_id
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
    FROM purchase_order_items poi
    JOIN purchase_orders po ON po.id = poi.purchase_order_id
    JOIN products p ON p.id = poi.product_id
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

-- ===== _money_impl_get_supplier_financial_summary(uuid) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_financial_summary(_supplier_id uuid)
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
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Pending order count
  SELECT COUNT(*)
  INTO _pending_order_count
  FROM purchase_orders WHERE supplier_id = _supplier_id AND status IN ('pending', 'draft');

  -- Last order date
  SELECT MAX(created_at)
  INTO _last_order_date
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM supplier_payments WHERE supplier_id = _supplier_id;

  -- DSO: Average days between order date and payment date
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      sp.payment_date::timestamp - po.created_at::timestamp
    )) / 86400)
  ))
  INTO _dso
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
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

-- ===== _money_impl_get_supplier_health_score(uuid) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_health_score(_supplier_id uuid)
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
  FROM suppliers s WHERE s.id = _supplier_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Supplier not found');
  END IF;

  -- Totals
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_purchases FROM purchase_orders WHERE supplier_id = _supplier_id AND status != 'cancelled';
  SELECT COALESCE(SUM(amount), 0) INTO _total_payments FROM supplier_payments WHERE supplier_id = _supplier_id;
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
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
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
      (SELECT SUM(sp2.amount) FROM supplier_payments sp2 WHERE sp2.supplier_id = po.supplier_id)
      * (po.total_amount / NULLIF((SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id AND po2.status != 'cancelled'), 0))
    , 0))
  ), 0)
  INTO _overdue_90_amount
  FROM purchase_orders po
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

-- ===== _money_impl_get_supplier_statement(uuid,date,date) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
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
    FROM purchase_orders po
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
    FROM supplier_payments sp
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
