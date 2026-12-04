-- PENDING, NOT APPLIED. FIX-070 / FIX-071: accounting actions are guarded by an accounting permission.
-- Waiting for Mohamed to confirm who may post purchase invoices and record supplier payments.
-- post_purchase_invoice    purchase_orders/edit -> accounting/create
-- record_supplier_payment  suppliers/edit       -> treasury/create
-- Effect (measured on the test company): admin and accountant keep working, the accountant GAINS
-- purchase-invoice posting (today blocked: purchase_orders is view-only), the storekeeper LOSES it.
-- Default-deny: a role with no row in role_section_permissions gets false.
-- To apply: move this file into supabase/migrations with the next timestamp.
-- To undo: re-create the two functions from 20261204220000 and earlier history, or swap the section names back.

CREATE OR REPLACE FUNCTION public.post_purchase_invoice(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _is_admin boolean;
  _journal jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'accounting', 'create') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.purchase_invoices WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.purchase_invoice_items WHERE invoice_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- Three-way match guard: a PO-backed invoice cannot post without a posted goods receipt.
  IF _row.purchase_order_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.goods_receipts g
      WHERE g.purchase_order_id = _row.purchase_order_id
        AND g.tenant_id = _tenant
        AND g.status = 'posted'
    ) THEN
      RETURN jsonb_build_object(
        'success', false,
        'error', 'no_goods_receipt',
        'message', 'لا يمكن ترحيل فاتورة مشتريات مرتبطة بأمر شراء بدون إيصال استلام مرحّل لنفس الأمر'
      );
    END IF;
  END IF;

  UPDATE public.purchase_invoices
  SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
  WHERE id = p_id;

  _journal := public.create_journal_for_purchase_invoice(p_id);

  SELECT * INTO _row FROM public.purchase_invoices WHERE id = p_id;

  _is_admin := has_role(auth.uid(), 'admin'::app_role);

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', p_id,
    'matching_status', _row.matching_status,
    'approval_required', _row.approval_required,
    'auto_approved', NOT _row.approval_required OR _is_admin,
    'journal', _journal
  );
END $function$;

CREATE OR REPLACE FUNCTION public.record_supplier_payment(_supplier_id uuid, _amount numeric, _payment_method text, _payment_date date, _reference_number text DEFAULT NULL::text, _notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _id uuid;
  _tenant uuid;
BEGIN
  -- Guard: supplier payments belong to whoever manages the supplier ledger.
  -- NOTE: section 'payments' is shared with customer payments, and the sales role
  -- legitimately holds payments/create for those; gating supplier payments on
  -- payments/create therefore let a sales user post a supplier payment (measured).
  -- The section table only has view/create/edit/delete, so the supplier side is
  -- gated on suppliers/edit: accountant and admin pass, sales/warehouse/hr/viewer do not.
  IF NOT public.check_section_permission(auth.uid(), 'treasury', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  _tenant := public.get_current_tenant();
  IF _tenant IS NULL THEN
    RAISE EXCEPTION 'no tenant for current user';
  END IF;
  IF _amount IS NULL OR _amount <= 0 THEN
    RAISE EXCEPTION 'invalid amount';
  END IF;

  -- Idempotency: the same reference for the same supplier is the same payment.
  -- A double click or a resend must not post a second payment and a second journal.
  IF _reference_number IS NOT NULL AND btrim(_reference_number) <> '' THEN
    SELECT id INTO _id
      FROM public.supplier_payments
     WHERE tenant_id = _tenant
       AND supplier_id = _supplier_id
       AND reference_number = _reference_number
     LIMIT 1;
    IF _id IS NOT NULL THEN
      RETURN _id;
    END IF;
  END IF;

  INSERT INTO public.supplier_payments (
    tenant_id, supplier_id, amount, payment_method, payment_date,
    reference_number, notes, created_by
  ) VALUES (
    _tenant, _supplier_id, _amount, _payment_method::public.payment_method, _payment_date,
    _reference_number, _notes, auth.uid()
  ) RETURNING id INTO _id;

  UPDATE public.suppliers
     SET current_balance = COALESCE(current_balance, 0) - _amount,
         last_transaction_date = _payment_date,
         updated_at = now()
   WHERE id = _supplier_id;

  -- Post the accounting entry (AP debit / cash-bank credit). Never blocks the payment.
  PERFORM public.create_journal_for_supplier_payment(_id);

  RETURN _id;
END
$function$;
