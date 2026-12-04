-- FIX-089 (PENDING, NOT APPLIED): the 14 authorized writers set the transaction-local flag app.writer as their FIRST statement.
-- Generated from pg_get_functiondef at 2026-12-04 14:14 Cairo; the only change per function is one added line after the first BEGIN:
--   PERFORM set_config('app.writer', '<function name>', true);   -- true = transaction-local, gone at COMMIT/ROLLBACK
-- Behaviour of every function is otherwise unchanged. The flag has no effect until the parent trigger (FIX-088, log-only) is replaced by an enforcing one.
-- save_* functions are NOT on the list (saving never changes a locked document). The allow-list is the table private.writer_allowlist in FIX-088.
-- ONE FUNCTIONAL FIX besides the flag, in reverse_payment_on_delete: the CASE returned text for the enum column payment_status, so
-- deleting ANY payment linked to an invoice failed with 'column payment_status is of type payment_status but expression is of type text'
-- (measured 2026-12-04 14:14, ROLLBACK, before this change; the whole delete aborts, so no partial effect). Fixed with ::payment_status casts.
-- SECOND FUNCTIONAL FIX, in post_delivery_note: it counted warnings with columns sync_logs does not have (endpoint, tenant_id, metadata) and raised 42703
-- on every call (measured 2026-12-04 14:14: status stayed draft). Counts rows by table_name/operation/record_id instead.
-- Known property: any SECURITY DEFINER function of ours could set the same flag; the flag names who SHOULD be writing, it is not a secret.
-- Order: apply FIX-088 first or this one first, both are safe alone.
-- Rollback: re-apply the previous function bodies (git history: pg_get_functiondef at the parent of this commit).

CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_cc uuid; v_pr uuid; v_dp uuid;
BEGIN
  PERFORM set_config('app.writer', 'post_document_atomic', true);
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      v_side := lower(v_line->>'side');
      v_amount := round(COALESCE((v_line->>'amount')::numeric, 0), 2);
      IF v_amount <= 0 THEN CONTINUE; END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
    RAISE;
  END;
END;
$function$;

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
  PERFORM set_config('app.writer', 'post_purchase_invoice', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'purchase_orders', 'edit') THEN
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
  IF COALESCE((_journal->>'success')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'JOURNAL_FAILED: %', COALESCE(_journal->>'error','unknown');
  END IF;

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

CREATE OR REPLACE FUNCTION public.post_delivery_note(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _warnings int;
BEGIN
  PERFORM set_config('app.writer', 'post_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status NOT IN ('draft','in_transit') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.delivery_note_items WHERE delivery_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  UPDATE public.delivery_notes
  SET status = 'delivered', posted_at = now(), posted_by = auth.uid(), updated_at = now()
  WHERE id = p_id;

  -- Count warnings just produced
  -- FIX-089: sync_logs has no endpoint/tenant_id/metadata columns (this SELECT raised 42703 on every call, so a delivery note could never be posted
  -- through this function). Count the warning rows apply_dn_stock_on_post (FIX-086) writes: table_name/operation/record_id/status.
  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE table_name = 'delivery_notes' AND operation = 'stock_warning' AND record_id = p_id
    AND created_at > now() - interval '5 seconds';

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count, 'stock_warnings', _warnings);
END $function$;

CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
BEGIN
  PERFORM set_config('app.writer', 'post_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  UPDATE public.goods_receipts
  SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id, 'items_processed', _items_count);
END $function$;

CREATE OR REPLACE FUNCTION public.cancel_delivery_note(p_id uuid, _reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _it record;
BEGIN
  PERFORM set_config('app.writer', 'cancel_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'delete') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status = 'cancelled' THEN RETURN jsonb_build_object('success', false, 'error', 'already_cancelled'); END IF;

  IF _row.status = 'delivered' THEN
    FOR _it IN SELECT * FROM public.delivery_note_items WHERE delivery_id = p_id LOOP
      INSERT INTO public.stock_movements
        (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
      VALUES
        (_tenant, _it.product_id, _it.variant_id, _row.warehouse_id, 'in', _it.delivered_qty,
         'delivery_note_cancel', p_id,
         'إلغاء DN ' || _row.delivery_number || COALESCE(' — ' || _reason, ''), auth.uid());

      UPDATE public.product_stock
      SET quantity = quantity + _it.delivered_qty, updated_at = now()
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = _row.warehouse_id;
    END LOOP;
  END IF;

  UPDATE public.delivery_notes
  SET status = 'cancelled',
      notes = COALESCE(notes,'') || E'\n[إلغاء] ' || COALESCE(_reason,''),
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id);
END $function$;

CREATE OR REPLACE FUNCTION public.cancel_goods_receipt(p_id uuid, _reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _it record;
BEGIN
  PERFORM set_config('app.writer', 'cancel_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'delete') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status = 'cancelled' THEN RETURN jsonb_build_object('success', false, 'error', 'already_cancelled'); END IF;

  -- If was posted: reverse stock movements
  IF _row.status = 'posted' THEN
    FOR _it IN SELECT * FROM public.goods_receipt_items WHERE receipt_id = p_id LOOP
      INSERT INTO public.stock_movements
        (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
      VALUES
        (_tenant, _it.product_id, _it.variant_id, _row.warehouse_id, 'out', _it.received_qty,
         'goods_receipt_cancel', p_id,
         'إلغاء GR ' || _row.receipt_number || COALESCE(' — ' || _reason, ''), auth.uid());

      UPDATE public.product_stock
      SET quantity = quantity - _it.received_qty, updated_at = now()
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = _row.warehouse_id;
    END LOOP;
  END IF;

  -- Bypass protect trigger: status going posted->cancelled is allowed because it's not posted->posted
  UPDATE public.goods_receipts
  SET status = 'cancelled',
      notes = COALESCE(notes,'') || E'\n[إلغاء] ' || COALESCE(_reason,''),
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id);
END $function$;

CREATE OR REPLACE FUNCTION public.void_invoice(_invoice_id uuid, _reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _inv record;
  _orig_journal record;
  _new_journal_id uuid;
  _new_journal_no text;
  _period_id uuid;
  _line record;
  _ln int := 1;
  _tenant uuid;
BEGIN
  PERFORM set_config('app.writer', 'void_invoice', true);
  SELECT * INTO _inv FROM public.invoices WHERE id = _invoice_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found';
  END IF;
  _tenant := _inv.tenant_id;

  -- FIX-034: the function is SECURITY DEFINER, so it reads the invoice regardless of
  -- RLS. Without these two checks any signed-in member of any company who knew an id
  -- could void another company's invoice. Service-role callers (auth.uid() is null) keep
  -- working, and the dispatcher path is unaffected.
  IF auth.uid() IS NOT NULL THEN
    IF _tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND';
    END IF;
    IF NOT public.check_section_permission(auth.uid(), 'invoices', 'delete') THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: voiding an invoice needs invoices delete'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF _inv.status = 'cancelled' THEN
    RAISE EXCEPTION 'Invoice already cancelled';
  END IF;

  IF _inv.paid_amount > 0 THEN
    RAISE EXCEPTION 'Cannot void invoice with payments. Refund payments first.';
  END IF;

  -- Find original journal
  SELECT * INTO _orig_journal
  FROM public.journals
  WHERE source_type = 'invoice' AND source_id = _invoice_id
    AND tenant_id = _tenant
  ORDER BY created_at ASC
  LIMIT 1;

  -- Find current open period for the void date (today)
  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id = _tenant
    AND CURRENT_DATE BETWEEN start_date AND end_date
    AND COALESCE(is_closed, false) = false
  LIMIT 1;

  IF _period_id IS NULL THEN
    RAISE EXCEPTION 'No open fiscal period for today';
  END IF;

  -- If a journal exists, create a reversing journal
  IF _orig_journal.id IS NOT NULL THEN
    _new_journal_no := 'REV-' || to_char(now(), 'YYYYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);

    INSERT INTO public.journals (
      tenant_id, journal_number, journal_date, description,
      fiscal_period_id, source_type, source_id, is_posted, posted_at,
      total_debit, total_credit, created_by
    ) VALUES (
      _tenant, _new_journal_no, CURRENT_DATE,
      'إلغاء الفاتورة ' || _inv.invoice_number || COALESCE(' — ' || _reason, ''),
      _period_id, 'invoice_void', _invoice_id, true, now(),
      _orig_journal.total_credit, _orig_journal.total_debit,
      auth.uid()
    ) RETURNING id INTO _new_journal_id;

    -- Reverse each line (swap debit and credit)
    FOR _line IN
      SELECT account_id, debit_amount, credit_amount, memo
      FROM public.journal_entries
      WHERE journal_id = _orig_journal.id
      ORDER BY line_number
    LOOP
      INSERT INTO public.journal_entries (
        tenant_id, journal_id, line_number, account_id,
        debit_amount, credit_amount, memo
      ) VALUES (
        _tenant, _new_journal_id, _ln, _line.account_id,
        COALESCE(_line.credit_amount, 0), COALESCE(_line.debit_amount, 0),
        'عكس: ' || COALESCE(_line.memo, '')
      );
      _ln := _ln + 1;
    END LOOP;
  END IF;

  -- Update invoice status
  UPDATE public.invoices
  SET status = 'cancelled',
      rejection_reason = COALESCE(_reason, rejection_reason),
      updated_at = now()
  WHERE id = _invoice_id;

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', _invoice_id,
    'reversing_journal_id', _new_journal_id,
    'reversing_journal_number', _new_journal_no
  );
END;
$function$;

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

  UPDATE public.customers
     SET current_balance = COALESCE(current_balance, 0) - v_cn.amount,
         updated_at = now()
   WHERE id = v_cn.customer_id AND tenant_id = v_tenant;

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
    UPDATE public.customers
    SET current_balance = COALESCE(current_balance, 0) + v_cn.amount, updated_at = now()
    WHERE id = v_cn.customer_id AND tenant_id = v_tenant;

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

CREATE OR REPLACE FUNCTION public.convert_invoice_to_delivery(p_invoice_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant UUID;
  v_inv RECORD;
  v_dn_id UUID;
  v_existing UUID;
  v_warehouse UUID;
  v_item_count INT;
BEGIN
  PERFORM set_config('app.writer', 'convert_invoice_to_delivery', true);
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT * INTO v_inv FROM public.invoices WHERE id = p_invoice_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found'; END IF;

  SELECT id INTO v_existing FROM public.delivery_notes WHERE invoice_id = p_invoice_id LIMIT 1;
  IF v_existing IS NOT NULL THEN
    RAISE EXCEPTION 'Delivery already exists for this invoice: %', v_existing;
  END IF;

  SELECT COUNT(*) INTO v_item_count FROM public.invoice_items WHERE invoice_id = p_invoice_id;
  IF v_item_count = 0 THEN
    RAISE EXCEPTION 'Cannot create delivery: invoice has no items';
  END IF;

  v_warehouse := p_warehouse_id;
  IF v_warehouse IS NULL THEN
    SELECT id INTO v_warehouse FROM public.warehouses
      WHERE tenant_id = v_tenant AND is_active = true
      ORDER BY created_at ASC LIMIT 1;
    IF v_warehouse IS NULL THEN
      RAISE EXCEPTION 'No active warehouse available for delivery';
    END IF;
  END IF;

  INSERT INTO public.delivery_notes (tenant_id, delivery_number, invoice_id, customer_id,
                                     warehouse_id, status, notes, created_by, delivery_date)
  VALUES (v_tenant,
          'DN-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6),
          p_invoice_id, v_inv.customer_id, v_warehouse, 'draft', v_inv.notes, auth.uid(), CURRENT_DATE)
  RETURNING id INTO v_dn_id;

  INSERT INTO public.delivery_note_items (tenant_id, delivery_id, product_id, variant_id,
                                          ordered_qty, delivered_qty, notes)
  SELECT v_tenant, v_dn_id, product_id, variant_id, quantity, quantity, notes
  FROM public.invoice_items WHERE invoice_id = p_invoice_id;

  RETURN v_dn_id;
END $function$;

CREATE OR REPLACE FUNCTION public.convert_order_to_invoice(p_order_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant UUID;
  v_order RECORD;
  v_inv_id UUID;
  v_inv_no TEXT;
  v_existing UUID;
  v_item_count INT;
BEGIN
  PERFORM set_config('app.writer', 'convert_order_to_invoice', true);
  IF NOT public.check_section_permission(auth.uid(), 'invoices', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;

  IF v_order.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot invoice a cancelled order'; END IF;

  SELECT id INTO v_existing FROM public.invoices WHERE order_id = p_order_id LIMIT 1;
  IF v_existing IS NOT NULL THEN RAISE EXCEPTION 'Invoice already exists for this order: %', v_existing; END IF;

  SELECT COUNT(*) INTO v_item_count FROM public.sales_order_items WHERE order_id = p_order_id;
  IF v_item_count = 0 THEN RAISE EXCEPTION 'Cannot invoice an order with no items'; END IF;

  IF COALESCE(v_order.total_amount, 0) <= 0 THEN
    RAISE EXCEPTION 'Cannot invoice an order with zero total';
  END IF;

  v_inv_no := 'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6);

  INSERT INTO public.invoices (tenant_id, invoice_number, order_id, customer_id, status, payment_status,
                               subtotal, discount_amount, tax_amount, total_amount, due_date, notes, created_by)
  VALUES (v_tenant, v_inv_no, p_order_id, v_order.customer_id, 'pending', 'pending',
          v_order.subtotal, v_order.discount_amount, v_order.tax_amount, v_order.total_amount,
          CURRENT_DATE + INTERVAL '30 days', v_order.notes, auth.uid())
  RETURNING id INTO v_inv_id;

  INSERT INTO public.invoice_items (tenant_id, invoice_id, product_id, variant_id, quantity, unit_price,
                                    discount_percentage, total_price, notes)
  SELECT v_tenant, v_inv_id, product_id, variant_id, quantity, unit_price, discount_percentage, total_price, notes
  FROM public.sales_order_items WHERE order_id = p_order_id;

  UPDATE public.sales_orders SET status = 'completed' WHERE id = p_order_id;
  RETURN v_inv_id;
END $function$;

CREATE OR REPLACE FUNCTION public.convert_quote_to_order(p_quote_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant UUID;
  v_quote RECORD;
  v_order_id UUID;
  v_order_no TEXT;
  v_item_count INT;
  v_rounding_count INT;
  v_warn_notes TEXT;
BEGIN
  PERFORM set_config('app.writer', 'convert_quote_to_order', true);
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT * INTO v_quote FROM public.quotes WHERE id = p_quote_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quote not found'; END IF;
  IF v_quote.status = 'converted' THEN RAISE EXCEPTION 'Quote already converted'; END IF;
  IF v_quote.status NOT IN ('accepted','sent') THEN
    RAISE EXCEPTION 'Only accepted/sent quotes can be converted (current: %)', v_quote.status;
  END IF;
  IF v_quote.valid_until < CURRENT_DATE THEN RAISE EXCEPTION 'Quote expired on %', v_quote.valid_until; END IF;

  SELECT COUNT(*) INTO v_item_count FROM public.quote_items WHERE quote_id = p_quote_id;
  IF v_item_count = 0 THEN RAISE EXCEPTION 'Cannot convert a quote with no items'; END IF;

  SELECT COUNT(*) INTO v_rounding_count
  FROM public.quote_items
  WHERE quote_id = p_quote_id AND quantity != FLOOR(quantity);

  v_warn_notes := COALESCE(v_quote.notes, '');
  IF v_rounding_count > 0 THEN
    v_warn_notes := v_warn_notes ||
      E'\n[تنبيه نظام] تم تقريب ' || v_rounding_count || ' بند(بنود) ذات كميات كسرية إلى أعداد صحيحة.';
  END IF;

  v_order_no := 'SO-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6);

  INSERT INTO public.sales_orders (tenant_id, order_number, customer_id, status, subtotal,
                                    discount_amount, tax_amount, total_amount, notes, created_by)
  VALUES (v_tenant, v_order_no, v_quote.customer_id, 'pending', v_quote.subtotal,
          v_quote.discount_amount, v_quote.tax_amount, v_quote.total_amount, v_warn_notes, auth.uid())
  RETURNING id INTO v_order_id;

  INSERT INTO public.sales_order_items (tenant_id, order_id, product_id, variant_id, quantity,
                                         unit_price, discount_percentage, total_price, notes)
  SELECT v_tenant, v_order_id, product_id, variant_id,
         GREATEST(1, ROUND(quantity)::INT),
         unit_price, discount_percentage, total_price, notes
  FROM public.quote_items WHERE quote_id = p_quote_id;

  UPDATE public.quotes SET status = 'converted', converted_order_id = v_order_id WHERE id = p_quote_id;
  RETURN v_order_id;
END $function$;

CREATE OR REPLACE FUNCTION public.merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _primary RECORD;
  _duplicate RECORD;
  _current_tenant uuid;
  _total_invoiced NUMERIC;
  _total_paid NUMERIC;
  _total_credit_notes NUMERIC;
BEGIN
  PERFORM set_config('app.writer', 'merge_customers_atomic', true);
  IF p_primary_id = p_duplicate_id THEN
    RAISE EXCEPTION 'Cannot merge a customer with itself';
  END IF;

  _current_tenant := public.get_current_tenant();
  IF _current_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501';
  END IF;

  SELECT id, name, tenant_id INTO _primary FROM customers WHERE id = p_primary_id;
  SELECT id, name, tenant_id INTO _duplicate FROM customers WHERE id = p_duplicate_id;

  IF _primary.id IS NULL OR _duplicate.id IS NULL THEN
    RAISE EXCEPTION 'Customer not found';
  END IF;

  IF _primary.tenant_id <> _current_tenant OR _duplicate.tenant_id <> _current_tenant THEN
    RAISE EXCEPTION 'Cannot merge customers across tenants' USING ERRCODE = '42501';
  END IF;

  -- Transfer all related records (including customer_notes now)
  UPDATE invoices SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE payments SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE sales_orders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE quotations SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_addresses SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_communications SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_reminders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE credit_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE attachments SET entity_id = p_primary_id::text WHERE entity_type = 'customer' AND entity_id = p_duplicate_id::text;

  -- Recalculate balance INCLUDING credit notes
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_invoiced FROM invoices WHERE customer_id = p_primary_id;
  SELECT COALESCE(SUM(amount), 0) INTO _total_paid FROM payments WHERE customer_id = p_primary_id;
  SELECT COALESCE(SUM(amount), 0) INTO _total_credit_notes FROM credit_notes WHERE customer_id = p_primary_id AND status != 'cancelled';

  UPDATE customers SET
    current_balance = _total_invoiced - _total_paid,
    total_purchases_cached = _total_invoiced,
    invoice_count_cached = (SELECT COUNT(*) FROM invoices WHERE customer_id = p_primary_id)
  WHERE id = p_primary_id;

  -- Delete the duplicate
  DELETE FROM customers WHERE id = p_duplicate_id AND tenant_id = _current_tenant;

  RETURN jsonb_build_object(
    'success', true,
    'message', 'تم دمج "' || _duplicate.name || '" في "' || _primary.name || '" بنجاح',
    'primary_id', p_primary_id,
    'deleted_id', p_duplicate_id,
    'credit_notes_transferred', _total_credit_notes
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM set_config('app.writer', 'reverse_payment_on_delete', true);
  -- Reverse customer balance (ADD back, not subtract)
  UPDATE customers 
  SET current_balance = current_balance + OLD.amount
  WHERE id = OLD.customer_id;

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

