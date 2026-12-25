-- 20261225236000_cash_single_writer.sql
--
-- مصدر واحد لحركة الخزنة في مسار حفظ الفاتورة النقدية — بيقفل النافذة اللي بدأت من 233000.
--
-- المشكلة: `save_invoice_with_items` بتكتب صف `cash_transactions` بإدخال يدوي بعد ما تدخل
-- صف الدفعة في `payments`، والتريجر `trg_sync_payment_cash_movement` بيكتب الصف نفسه كمان.
-- النتيجة: حركتين لنفس الدفعة والرصيد بيتزوّد مرتين.
--
-- الملف ده بيعمل كل حاجة في **ترانساكشن واحدة** بالترتيب ده:
--   ١) توكيد وجود التريجر الأصلي (نسخة 233000) — لو مش موجود، الترانساكشن بتفشل.
--   ٢) فحص تكرار قائم على `cash_transactions` قبل إنشاء الفهرس — لو فيه تكرار، بتفشل برسالة
--      واضحة (`DUPLICATE_PAYMENT_MOVEMENTS_FOUND`) وبلا أي حذف. المعالجة مسار منفصل.
--   ٣) إزالة الإدخال اليدوي من `save_invoice_with_items` (جسم main − بلوك واحد).
--   ٤) إنشاء الفهرس الجزئي `uq_cash_tx_payment_ref`.
--   ٥) استبدال تريجر الدفعة بنسخة `ON CONFLICT` + تحقق كامل من الخزنة.
--   ٦) توكيد صارم لربط التريجرات الحرجة.
--   ٧) شيل تجميد كتابة النقدية اللي حطه 20261225230000 (أول الحزمة).
--
-- «الكاتب الوحيد» هنا = **حركة الخزنة في المسار المعدّل**. مش ادعاء عن `paid_amount`:
-- `_payment_row_and_journal` في 233000 لسه بيكتب `paid_amount` و`payment_status` بـUPDATE
-- على `invoices`، وده كاتب مشروع ومقصود في الطبقة دي.

BEGIN;

-- ===== ١) التريجر الأصلي لازم يكون موجود قبل أي تغيير =====
DO $pre$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
      JOIN pg_class c ON c.oid = t.tgrelid
      JOIN pg_proc p  ON p.oid = t.tgfoid
     WHERE t.tgname = 'trg_sync_payment_cash_movement'
       AND c.relname = 'payments'
       AND NOT t.tgisinternal
       AND p.proname = 'sync_payment_cash_movement'
  ) THEN
    RAISE EXCEPTION 'ORIGINAL_TRIGGER_MISSING: trg_sync_payment_cash_movement مش موجود على payments — الترتيب غلط، الحزمة اتوقفت'
      USING ERRCODE = 'check_violation';
  END IF;
END
$pre$;

-- ===== ٢) فحص تكرار قبل الفهرس — بيفشل بوضوح وبلا حذف =====
DO $dup$
DECLARE
  v_n int;
  v_sample text;
BEGIN
  SELECT count(*), min(reference_id::text)
    INTO v_n, v_sample
    FROM (SELECT reference_id
            FROM public.cash_transactions
           WHERE reference_type = 'payment'
           GROUP BY reference_id
          HAVING count(*) > 1) d;

  IF v_n > 0 THEN
    RAISE EXCEPTION 'DUPLICATE_PAYMENT_MOVEMENTS_FOUND: % دفعة عندها أكتر من حركة كاش (مثال: %). '
                    'الفهرس الفريد مش هيتعمل. راجع البيانات كمسار منفصل — الحزمة مش بتحذف حركات.',
                    v_n, v_sample
      USING ERRCODE = 'check_violation';
  END IF;
END
$dup$;

-- ===== ٣) إزالة الإدخال اليدوي (جسم main − بلوك واحد) =====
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
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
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
      COALESCE(v_status, 'draft'::document_status),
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

      INSERT INTO public.payments (
        invoice_id, customer_id, amount, payment_method, payment_date, notes, created_by, tenant_id, cash_register_id
      ) VALUES (
        v_id, v_customer, v_paid, 'cash'::payment_method, CURRENT_DATE,
        'دفعة تلقائية — فاتورة نقدية', auth.uid(), v_tenant, v_register
      ) RETURNING id INTO v_payment_id;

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

-- ===== ٤) الفهرس الجزئي =====
CREATE UNIQUE INDEX IF NOT EXISTS uq_cash_tx_payment_ref
  ON public.cash_transactions (reference_type, reference_id)
  WHERE reference_type = 'payment';

-- ===== ٥) تريجر الدفعة: ON CONFLICT + تحقق كامل من الخزنة =====
CREATE OR REPLACE FUNCTION public.sync_payment_cash_movement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- حركة للنقدي بس: أي طريقة دفع تانية مالهاش أثر على الخزنة حتى لو الحقل اتملى
    IF NEW.payment_method <> 'cash'::public.payment_method OR NEW.cash_register_id IS NULL THEN
      RETURN NULL;
    END IF;

    SELECT r.id, r.tenant_id, r.is_active INTO v_reg
      FROM public.cash_registers r WHERE r.id = NEW.cash_register_id FOR UPDATE;

    IF v_reg.id IS NULL THEN
      RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
    END IF;
    IF v_reg.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
    END IF;
    IF NOT v_reg.is_active THEN
      RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول' USING ERRCODE = 'check_violation';
    END IF;

    -- القيد الفريد هو الحارس النهائي: أي كتابة تانية لنفس الدفعة بتترمي، مهما كان مصدرها
    INSERT INTO public.cash_transactions (
      tenant_id, register_id, transaction_type, amount, balance_after,
      reference_type, reference_id, description, created_by
    ) VALUES (
      NEW.tenant_id, NEW.cash_register_id, 'income', NEW.amount, 0,
      'payment', NEW.id,
      'تحصيل: ' || COALESCE(NEW.payment_number, NEW.id::text), NEW.created_by
    )
    ON CONFLICT (reference_type, reference_id) WHERE reference_type = 'payment' DO NOTHING;

    RETURN NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'payment' AND t.reference_id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_payment_cash_movement() FROM PUBLIC, anon, authenticated, service_role;


-- ===== ٦) توكيد صارم: كل تريجر حرج — موجود · مفعّل · الدالة الصح · التوقيت والحدث الصح =====
DO $guard$
DECLARE
  r      record;
  v_row  record;
  v_bad  text[] := ARRAY[]::text[];
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('payments', 'trg_sync_payment_cash_movement',      'sync_payment_cash_movement',      1+4+8,    true,  ARRAY[4,8],  ARRAY[16]),
      ('expenses', 'trg_sync_expense_cash_movement',      'sync_expense_cash_movement',      1+16,     true,  ARRAY[16],   ARRAY[4,8]),
      ('payments', 'trg_prevent_posted_payment_mutation', 'prevent_posted_payment_mutation', 1+2+8+16, false, ARRAY[8,16], ARRAY[4])
    ) AS v(tbl, trg, fn, want_tgtype, want_after, want_events, forbid_events)
  LOOP
    SELECT t.tgenabled, t.tgtype, t.tgconstraint, p.proname AS fn_name
      INTO v_row
      FROM pg_trigger t
      JOIN pg_class c     ON c.oid = t.tgrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_proc p      ON p.oid = t.tgfoid
     WHERE t.tgname = r.trg AND c.relname = r.tbl AND n.nspname = 'public' AND NOT t.tgisinternal;

    IF NOT FOUND THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': مش موجود على الجدول الصح')::text; CONTINUE;
    END IF;
    IF v_row.tgenabled <> 'O' THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': مش مفعّل (tgenabled=' || v_row.tgenabled::text || ')')::text;
    END IF;
    IF v_row.fn_name <> r.fn THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': الدالة المرتبطة غلط -> ' || v_row.fn_name)::text;
    END IF;
    IF v_row.tgtype <> r.want_tgtype THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': tgtype=' || v_row.tgtype || ' والمطلوب ' || r.want_tgtype)::text;
    END IF;
    IF (v_row.tgtype & 1) <> 1 THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': مش FOR EACH ROW')::text;
    END IF;
    IF r.want_after AND ((v_row.tgtype & 2) = 2 OR (v_row.tgtype & 64) = 64) THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': التوقيت مش AFTER')::text;
    END IF;
    IF NOT r.want_after AND (v_row.tgtype & 2) <> 2 THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': التوقيت مش BEFORE')::text;
    END IF;
    IF NOT (r.want_events <@ ARRAY(SELECT e FROM unnest(ARRAY[4,8,16,32]) e WHERE (v_row.tgtype & e) = e)) THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': ناقص حدث مطلوب')::text;
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(r.forbid_events) e WHERE (v_row.tgtype & e) = e) THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': فيه حدث زيادة مش مسموح')::text;
    END IF;
    IF v_row.tgconstraint <> 0 THEN
      v_bad := v_bad || (r.tbl || '.' || r.trg || ': تريجر قيد مش تريجر مستقل')::text;
    END IF;
  END LOOP;

  IF array_length(v_bad, 1) IS NOT NULL THEN
    RAISE EXCEPTION 'TRIGGER_BINDING_INVALID: %', array_to_string(v_bad, ' | ') USING ERRCODE = 'check_violation';
  END IF;
END
$guard$;

-- ===== ٧) شيل تجميد كتابة النقدية =====
DROP TRIGGER IF EXISTS zz_cash_write_freeze ON public.payments;
REVOKE ALL ON FUNCTION public.block_cash_writes_during_window() FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.block_cash_writes_during_window();

COMMIT;
