-- معرّفات محجوبة من المستودع العام — تتحدد وقت التشغيل
-- 20261209142300_invoice_paid_amount_single_writer.rollback.sql
-- sha256(body, before the identifiers were redacted) = 2f10eb983b3c9d6f75d06e6eecdeddbca1072e24c14f33a6e349544d00ac53c1
-- sha256(body, now)                                 = eca91b1d0488a558cfa4464626c9b66b985c56801d1279b8f229af413c21c4c3
--
-- Rollback for 20261209142300_invoice_paid_amount_single_writer.sql.
-- Takes public.invoices.paid_amount back to the writers that existed before 2026-12-09 12:23 UTC, and drops the guard trigger.
-- The migration it reverses is applied on the published database; this file has not been run anywhere.
-- Not pushed.
BEGIN;

-- (a) recompute the two rows the package corrected, only if the function is still there
DO $rb$
DECLARE
  v_changed integer;
  r         record;
BEGIN
  IF to_regprocedure('public.recompute_invoice_paid_amount(uuid,uuid)') IS NULL THEN
    RAISE NOTICE 'ROLLBACK recompute pass SKIPPED: public.recompute_invoice_paid_amount(uuid,uuid) does not exist';
    RETURN;
  END IF;

  CREATE TEMP TABLE _paid_before_rb ON COMMIT DROP AS
    SELECT i.id, i.invoice_number, i.paid_amount, i.payment_status FROM public.invoices i;

  PERFORM public.recompute_invoice_paid_amount('{{INVOICE_ID_A}}'::uuid, NULL);
  PERFORM public.recompute_invoice_paid_amount('7e577012-0000-4000-8000-000000000000'::uuid, NULL);

  FOR r IN
    SELECT b.invoice_number, b.paid_amount AS before_paid, i.paid_amount AS after_paid,
           b.payment_status AS before_status, i.payment_status AS after_status
      FROM _paid_before_rb b JOIN public.invoices i ON i.id = b.id
     WHERE b.paid_amount IS DISTINCT FROM i.paid_amount
        OR b.payment_status IS DISTINCT FROM i.payment_status
     ORDER BY b.invoice_number
  LOOP
    RAISE NOTICE 'ROLLBACK recompute changed % : paid % -> % | status % -> %',
      r.invoice_number, r.before_paid, r.after_paid, r.before_status, r.after_status;
  END LOOP;

  SELECT count(*) INTO v_changed
    FROM _paid_before_rb b JOIN public.invoices i ON i.id = b.id
   WHERE b.paid_amount IS DISTINCT FROM i.paid_amount
      OR b.payment_status IS DISTINCT FROM i.payment_status;
  RAISE NOTICE 'ROLLBACK recompute changed_total=%', v_changed;
END
$rb$;

-- (b) the writer guard (r3 names it zzz_ so it fires last among the BEFORE triggers)
DROP TRIGGER IF EXISTS zzz_guard_invoice_paid_amount ON public.invoices;
DROP TRIGGER IF EXISTS trg_guard_invoice_paid_writer ON public.invoices;
DROP FUNCTION IF EXISTS public.guard_invoice_paid_amount_writer();

-- (b2) the total_amount trigger from part 7 - dropped before the function it calls
DROP TRIGGER IF EXISTS trg_sync_invoice_paid_amount_on_total ON public.invoices;
DROP FUNCTION IF EXISTS public.sync_invoice_paid_amount_from_total();

-- (c) the sync triggers and the functions they call
DROP TRIGGER IF EXISTS trg_sync_invoice_paid_amount ON public.payments;
DROP TRIGGER IF EXISTS trg_sync_invoice_paid_amount_credit_notes ON public.credit_notes;

DROP FUNCTION IF EXISTS public.sync_invoice_paid_amount_from_payments();
DROP FUNCTION IF EXISTS public.sync_invoice_paid_amount_from_credit_notes();
DROP FUNCTION IF EXISTS public.recompute_invoice_paid_amount(uuid, uuid);

-- (d) the three functions go back to writing the two columns themselves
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
      COALESCE(v_status, 'draft'::document_status),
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

  -- Pre-flight validation
  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  -- Recompute amount from items if any exist
  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  -- حماية: إشعار الدائن لا يتجاوز المتبقي على الفاتورة (total_amount - paid_amount)
  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  UPDATE public.invoices
     SET paid_amount = LEAST(COALESCE(total_amount, 0), COALESCE(paid_amount, 0) + v_cn.amount),
         payment_status = CASE
           WHEN COALESCE(paid_amount, 0) + v_cn.amount >= COALESCE(total_amount, 0) THEN 'paid'
           WHEN COALESCE(paid_amount, 0) + v_cn.amount > 0 THEN 'partial'
           ELSE payment_status
         END,
         updated_at = now()
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;

  UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
   WHERE id = p_credit_note_id;

  BEGIN
    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_stock_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  BEGIN
    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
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

  IF v_cn.status = 'confirmed' THEN
    UPDATE public.invoices
    SET paid_amount = GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount),
        payment_status = (CASE
          WHEN GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount) >= COALESCE(total_amount, 0) THEN 'paid'
          WHEN GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount) > 0 THEN 'partial'
          ELSE 'pending'
        END)::public.payment_status,
        updated_at = now()
    WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;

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

    BEGIN
      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
    EXCEPTION WHEN OTHERS THEN
      v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
    END;
  END IF;

  UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
  WHERE id = p_credit_note_id;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;
$function$;

-- (e) reverse_payment_on_delete goes back to decrementing paid_amount
CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM set_config('app.writer', 'reverse_payment_on_delete', true);
  -- Reverse invoice paid_amount if linked
  IF OLD.invoice_id IS NOT NULL THEN
    UPDATE invoices
    SET 
      paid_amount = GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount),
      payment_status = CASE
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) <= 0 THEN 'pending'::payment_status
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) < total_amount THEN 'partial'::payment_status
        ELSE 'paid'::payment_status
      END
    WHERE id = OLD.invoice_id;
  END IF;

  RETURN OLD;
END;
$function$;

COMMIT;
