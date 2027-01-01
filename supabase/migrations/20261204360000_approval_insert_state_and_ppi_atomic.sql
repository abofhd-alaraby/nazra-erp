-- FIX-022 insert hardening + FIX-070 atomicity (no permission changes)
-- 1) New approval requests must be pending, owned by the caller, unconsumed.
CREATE POLICY approval_requests_insert_state ON public.approval_requests
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (status = 'pending' AND requested_by = auth.uid() AND consumed_at IS NULL);

-- 2) Read policy: user_roles join is limited to the current tenant.
DROP POLICY approval_requests_read_scoped ON public.approval_requests;
CREATE POLICY approval_requests_read_scoped ON public.approval_requests FOR SELECT TO authenticated
  USING (((tenant_id = get_current_tenant()) AND ((requested_by = auth.uid()) OR has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'accountant'::app_role) OR (EXISTS ( SELECT 1
   FROM (approval_chains c
     JOIN user_roles ur ON ((ur.user_id = auth.uid()) AND (ur.tenant_id = get_current_tenant())))
  WHERE ((c.tenant_id = get_current_tenant()) AND c.is_active AND (c.entity_type = approval_requests.request_type) AND ((ur.role)::text = ANY (c.approver_roles))))))));

-- 3) Purchase invoice posting is atomic: if the journal is not created, everything rolls back.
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
