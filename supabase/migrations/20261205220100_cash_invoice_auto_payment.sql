-- 20261205220100_cash_invoice_auto_payment
-- A cash invoice is created already paid, and the receipt is a real row in payments, written
-- in the same transaction as the invoice.
--
-- Decisions taken by Main on 2026-12-05 22:03 EET:
--   * full amount only; a partial cash payment keeps going through the payments screen
--   * on edit, payment_status is recomputed from paid_amount against the new total
--   * changing payment_method is refused once the invoice has any payment
--   * void_invoice keeps refusing a paid invoice (a paid cash invoice is cancelled with a
--     credit note, not a void); nothing here touches void_invoice
--   * no backfill of existing invoices
--   * no cash_transactions / cash_registers movement: an invoice has no register, and nothing
--     in the system links a payment to a register today
--
-- Dependencies: this branch sits on feat/coa-balance-db, so the customer balance is recomputed
-- by the zzz_payments trigger of item 6 and is not written here. On a branch without item 6 the
-- balance would have to be adjusted explicitly with atomic_customer_balance_update, which item
-- 6 removes.
--
-- payment_number is left to the BEFORE INSERT triggers: generate_payment_number writes one,
-- then assign_doc_number overwrites it from document_counters.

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
      notes, created_by, tenant_id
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
      v_tenant
    )
    RETURNING id INTO v_id;

    IF v_paid > 0 THEN
      INSERT INTO public.payments (
        invoice_id, customer_id, amount, payment_method, payment_date, notes, created_by, tenant_id
      ) VALUES (
        v_id, v_customer, v_paid, 'cash'::payment_method, CURRENT_DATE,
        'دفعة تلقائية — فاتورة نقدية', auth.uid(), v_tenant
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
END $function$
