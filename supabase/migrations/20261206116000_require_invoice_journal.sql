-- تقفيل الطرق التلاتة اللي بتخلي فاتورة approved من غير قيد، وتوحيد قواعد الترحيل في مكان واحد.
--
-- 1) post_invoice_journal(_invoice_id): المكان الوحيد اللي بيبني سطور قيد الفاتورة ويستدعي
--    post_document_atomic. الحسابات بتتحل من posting_account_map بمفاتيح
--    (AR, REVENUE, VAT_PAYABLE, SALES_DISCOUNT). مفيش أرقام حسابات ولا قواعد مكررة في أي مكان تاني.
-- 2) approve_invoice_posted(_invoice_id): الاعتماد والترحيل في ترانساكشن واحد. لو الترحيل فشل،
--    الاعتماد بيرجع معاه. مفيش اعتماد بلا قيد.
-- 3) trg_require_invoice_journal: قيد مؤجل (DEFERRABLE INITIALLY DEFERRED) على INSERT وعلى
--    UPDATE OF approval_status. أي فاتورة بتبقى approved لازم يكون لها قيد في نفس الترانساكشن.
--    مؤجل عشان مسار الترحيل نفسه بيدخل الفاتورة الأول وبعدها القيد.
--    **التركيب نفسه في آخر الملف (v7)** — قبل كده كان مكتوب هنا بس ومفيش `CREATE TRIGGER` في أي ملف،
--    فالثغرة كانت مفتوحة والبوابة بتعدّي.
-- 4) save_invoice_with_items بيستدعي post_invoice_journal بدل السطور المكررة.

-- v5 (2026-12-07): التغيير الوحيد عن v4 هو سطر حارس الحالة — <> بقت IS DISTINCT FROM
-- (الـ<> مع NULL بترجّع NULL فبتعدّي). باقي الملف بايت-بايت زي v4.

-- v7 (2026-12-07): التغيير الوحيد: **تركيب التريجر فعليًا** في آخر الملف. الهيدر كان بيوصفه من v1
-- ومفيش `CREATE TRIGGER` في الحزمة كلها (صفر)، ورول‑باك الدوال كان بيدروب تريجر مش موجود.
-- `CONSTRAINT TRIGGER … DEFERRABLE INITIALLY DEFERRED` عشان مسار الترحيل بيدخل الفاتورة الأول وبعدها القيد.

-- v6 (2026-12-07): السبب: الفاتورة المعلقة مش إيراد ومش مستحق لحد الاعتماد (اعتماد 2026-12-06 09:37:25).
-- مسار الإنشاء بقى يكتب approval_status='draft' بدل 'approved'، وأعمدة approved_by / approved_at /
-- approval_source اتشالت من الـINSERT (تبقى NULL لحد الاعتماد).
-- المصدر: supabase/functions/approve-invoice/index.ts:165,174 — التقديم خطوة مستقلة بتحوّل draft → pending،
-- فالاعتماد بقى خطوة قايمة: submit (draft → pending) ثم approve_invoice_posted.
-- التغيير عن v5: قايمة أعمدة الـINSERT وقيمها بس، زائد الهيدر ده.
--
-- تقديم الفاتورة (draft → pending) **مش في الملف ده**: بيحصل في
-- `supabase/functions/approve-invoice/index.ts` **سطر 174** بـUPDATE مباشر على `invoices`
-- (`approval_status='pending'` و`submitted_at=now()`)، بعد فحص **سطر 165** إن الحالة `draft`.
-- **الملف ده مفيش فيه دالة تقديم**، و`approve_invoice_posted` بتقبل `draft` و`pending` الاتنين،
-- وبتملّي `submitted_at` لو NULL وقت الاعتماد.
--
-- ⚠️ الملف ده **دوال بس** — مفيش فيه أي ALTER TABLE. أعمدة شاشة الفاتورة v5
-- (warehouse_id · credit_override_reason) في ملف منفصل: `20261206115950_1a_columns_v6.sql`،
-- وبيتنفّذ **قبله**.

CREATE OR REPLACE FUNCTION public.post_invoice_journal(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_inv record;
  v_lines jsonb;
BEGIN
  SELECT i.id, i.tenant_id, i.invoice_number, i.created_at, i.subtotal, i.discount_amount,
         i.tax_amount, i.total_amount, i.status, i.approval_status
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF NOT public.is_approved_invoice(v_inv.status, v_inv.approval_status) THEN
    RAISE EXCEPTION 'INVOICE_NOT_APPROVED: لا يمكن ترحيل فاتورة غير معتمدة'
      USING ERRCODE = 'check_violation';
  END IF;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_code','AR','side','debit','amount', v_inv.total_amount,
                       'memo','ذمم العملاء — ' || v_inv.invoice_number),
    jsonb_build_object('account_code','REVENUE','side','credit','amount', v_inv.subtotal,
                       'memo','إيراد مبيعات — ' || v_inv.invoice_number),
    jsonb_build_object('account_code','VAT_PAYABLE','side','credit','amount', v_inv.tax_amount,
                       'memo','ضريبة القيمة المضافة — ' || v_inv.invoice_number),
    jsonb_build_object('account_code','SALES_DISCOUNT','side','debit','amount', v_inv.discount_amount,
                       'memo','خصم مسموح به — ' || v_inv.invoice_number)
  );

  RETURN public.post_document_atomic(
    'invoice.approved', 'invoice', _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
      'journal_date', (v_inv.created_at AT TIME ZONE 'Africa/Cairo')::date,
      'description', 'فاتورة مبيعات رقم ' || v_inv.invoice_number,
      'lines', v_lines
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NOT NULL THEN
    IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
    END IF;
    IF NOT (public.has_role(auth.uid(), 'admin'::public.app_role)
            OR public.has_role(auth.uid(), 'accountant'::public.app_role)) THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج دور مدير النظام أو محاسب'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;

  -- حارس الحالة (v6): المسموح draft أو pending.
  --   * 'approved' اتعالج فوق بـALREADY_APPROVED (قبل الحارس ده).
  --   * NULL مرفوض صريح: الـNOT IN مع NULL بترجّع NULL فبتعدّي — فالفحص على NULL قبله.
  --   * المسودة (draft) بتتعمد من غير خطوة تقديم؛ عشان كده الاعتماد بيملّي submitted_at لو NULL.
  IF v_inv.approval_status IS NULL OR v_inv.approval_status NOT IN ('draft','pending') THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح draft أو pending', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = COALESCE(auth.uid(), approved_by),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  v_journal := public.post_invoice_journal(_invoice_id);

  RETURN jsonb_build_object('success', true, 'invoice_id', _invoice_id,
                            'journal_id', v_journal, 'new_status', 'approved');
END;
$function$;

-- القيد المؤجل: أي فاتورة approved لازم يكون لها قيد في نفس الترانساكشن
CREATE OR REPLACE FUNCTION public.require_invoice_journal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_old_status text;
BEGIN
  IF NEW.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NULL;
  END IF;
  IF NEW.status = 'cancelled' THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    v_old_status := OLD.approval_status;
    IF v_old_status IS NOT DISTINCT FROM 'approved' THEN
      RETURN NULL;
    END IF;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journals j
     WHERE j.source_type = 'invoice' AND j.source_id = NEW.id
  ) THEN
    RAISE EXCEPTION 'APPROVED_WITHOUT_JOURNAL: الفاتورة % معتمدة بدون قيد محاسبي', NEW.invoice_number
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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

  -- الترحيل المحاسبي في نفس الترانساكشن: فاتورة بدون قيد مرفوضة.
  -- الحسابات بتتحل من posting_account_map بمفاتيح، مش بأرقام مكتوبة هنا.
  -- التكرار ممنوع: post_document_atomic بيرجع القيد الموجود لنفس (المستأجر، المستند، الحدث).
  IF EXISTS (
    SELECT 1 FROM public.invoices i
     WHERE i.id = v_id
       AND public.is_approved_invoice(i.status, i.approval_status)
  ) THEN
    BEGIN
      PERFORM public.post_invoice_journal(v_id);
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'INVOICE_NOT_POSTED: الفاتورة لم تُحفظ — تعذّر ترحيل القيد المحاسبي. % (%)', SQLERRM, SQLSTATE
        USING ERRCODE = 'check_violation';
    END;
  END IF;

  RETURN v_id;
END $function$;

-- ===== v7: تركيب التريجر (قيد مؤجل — الفحص عند COMMIT) =====
-- الدالة require_invoice_journal() كانت متعرّفة من v1 ومش متركّبة على أي جدول.
-- `CREATE OR REPLACE CONSTRAINT TRIGGER` مش مدعومة على PG 16.2 (مقاسة: ERROR: not supported)
-- ⇒ DROP ثم CREATE. الـDROP آمن لو التريجر مش موجود.
drop trigger if exists trg_require_invoice_journal on public.invoices;
create constraint trigger trg_require_invoice_journal
  after insert or update of approval_status on public.invoices
  deferrable initially deferred
  for each row
  execute function public.require_invoice_journal();
