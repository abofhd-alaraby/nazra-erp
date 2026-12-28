-- إرجاع التريجر لتعريفه الأصلي (على status بس)
drop trigger if exists trg_pinv_matching on public.purchase_invoices;
create trigger trg_pinv_matching
  before update of status on public.purchase_invoices
  for each row execute function public.compute_three_way_matching();

-- H13 · رجوع — بيرجّع الكائنات التلاتة لأصلها بالحرف
-- (١) العمود الجديد + قيده  (٢) compute_three_way_matching  (٣) post_purchase_invoice

alter table public.purchase_invoices drop constraint if exists pinv_goods_receipt_fk;
alter table public.purchase_invoices drop column if exists goods_receipt_id;
CREATE OR REPLACE FUNCTION public.compute_three_way_matching()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _has_gr boolean := false;
  _over boolean := false;
  _under boolean := false;
  _it record;
  _received numeric;
BEGIN
  IF NOT (OLD.status = 'draft' AND NEW.status = 'posted') THEN
    RETURN NEW;
  END IF;

  -- If no PO linked => cannot match
  IF NEW.purchase_order_id IS NULL THEN
    NEW.matching_status := 'no_receipt';
    NEW.approval_required := true;
    RETURN NEW;
  END IF;

  -- Check GR existence
  SELECT EXISTS (
    SELECT 1 FROM public.goods_receipts
    WHERE purchase_order_id = NEW.purchase_order_id
      AND status = 'posted'
      AND tenant_id = NEW.tenant_id
  ) INTO _has_gr;

  IF NOT _has_gr THEN
    NEW.matching_status := 'no_receipt';
    NEW.approval_required := true;

    IF auth.uid() IS NOT NULL THEN
      INSERT INTO public.sync_logs (user_id, table_name, operation, record_id, status, error_message)
      VALUES (auth.uid(), 'purchase_invoices', 'matching_warning', NEW.id, 'warning',
              'Purchase invoice ' || COALESCE(NEW.invoice_number,'') || ' posted without any goods receipt (po ' || COALESCE(NEW.purchase_order_id::text,'-') || ')');
    ELSE
      RAISE WARNING 'Purchase invoice % posted without any goods receipt (no user for sync_logs)', NEW.invoice_number;
    END IF;
    RETURN NEW;
  END IF;

  -- Compare per item
  FOR _it IN SELECT product_id, COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) AS vk, SUM(quantity) AS qty
             FROM public.purchase_invoice_items
             WHERE invoice_id = NEW.id
             GROUP BY product_id, COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
  LOOP
    SELECT COALESCE(SUM(received_qty), 0) INTO _received
    FROM public.goods_receipt_items gri
    JOIN public.goods_receipts gr ON gr.id = gri.receipt_id
    WHERE gr.purchase_order_id = NEW.purchase_order_id
      AND gr.status = 'posted'
      AND gri.product_id = _it.product_id
      AND COALESCE(gri.variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = _it.vk;

    IF _it.qty > _received THEN _over := true; END IF;
    IF _it.qty < _received THEN _under := true; END IF;
  END LOOP;

  IF _over THEN
    NEW.matching_status := 'over_received';
    NEW.approval_required := true;
    IF auth.uid() IS NOT NULL THEN
      INSERT INTO public.sync_logs (user_id, table_name, operation, record_id, status, error_message)
      VALUES (auth.uid(), 'purchase_invoices', 'matching_warning', NEW.id, 'warning',
              'Invoice ' || COALESCE(NEW.invoice_number,'') || ' quantity exceeds received quantity');
    ELSE
      RAISE WARNING 'Invoice % quantity exceeds received quantity (no user for sync_logs)', NEW.invoice_number;
    END IF;
  ELSIF _under THEN
    NEW.matching_status := 'under_received';
    NEW.approval_required := false;
  ELSE
    NEW.matching_status := 'matched';
    NEW.approval_required := false;
  END IF;

  RETURN NEW;
END $function$;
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
