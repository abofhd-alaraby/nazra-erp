-- FIX-079 follow-up (PENDING, not applied): save_invoice_with_items and save_quotation_with_items are
-- SECURITY DEFINER, so they bypass trg_guard_child_lines_posted and can rewrite lines of a posted invoice
-- or a converted quote (measured 2026-12-04 12:50:49: quantity 1 -> 999 for admin and sales).
-- Fix: the same posted test, applied at the start of these two functions.
CREATE OR REPLACE FUNCTION public._assert_document_lines_editable(_parent text, _id uuid)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE _s text := public._parent_doc_status(_parent, _id); _frozen boolean;
BEGIN
  _frozen := CASE _parent
    WHEN 'invoices' THEN _s = 'completed' OR public._has_posted_journal('invoice', _id)
    WHEN 'quotes'   THEN _s = 'converted'
    ELSE false END;
  IF _frozen THEN
    RAISE EXCEPTION 'POSTED_DOCUMENT_LINES_FROZEN: % % is %', _parent, _id, _s USING ERRCODE='check_violation';
  END IF;
END $f$;
REVOKE ALL ON FUNCTION public._assert_document_lines_editable(text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._assert_document_lines_editable(text,uuid) TO authenticated, service_role;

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
BEGIN
  IF p_id IS NOT NULL THEN PERFORM public._assert_document_lines_editable('invoices', p_id); END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NULL THEN
    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, paid_amount, due_date,
      notes, created_by, tenant_id
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE((p_header->>'status')::document_status, 'pending'::document_status),
      COALESCE((p_header->>'payment_status')::payment_status, 'pending'::payment_status),
      COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method),
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      COALESCE((p_header->>'total_amount')::numeric, 0),
      COALESCE((p_header->>'paid_amount')::numeric, 0),
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      COALESCE(NULLIF(p_header->>'created_by','')::uuid, auth.uid()),
      v_tenant
    )
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE((p_header->>'status')::document_status, status),
      payment_status  = COALESCE((p_header->>'payment_status')::payment_status, payment_status),
      payment_method  = COALESCE((p_header->>'payment_method')::payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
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

CREATE OR REPLACE FUNCTION public.save_quotation_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_id     uuid;
  v_tenant uuid := public.get_current_tenant();
  v_action text := CASE WHEN p_id IS NULL THEN 'create' ELSE 'edit' END;
BEGIN
  IF p_id IS NOT NULL THEN PERFORM public._assert_document_lines_editable('quotes', p_id); END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NULL THEN
    INSERT INTO public.quotes (
      customer_id, quote_date, valid_until, notes,
      subtotal, discount_amount, tax_amount, total_amount,
      created_by, tenant_id, status
    ) VALUES (
      (p_header->>'customer_id')::uuid,
      COALESCE(NULLIF(p_header->>'quote_date','')::date, CURRENT_DATE),
      NULLIF(p_header->>'valid_until','')::date,
      NULLIF(p_header->>'notes',''),
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      COALESCE((p_header->>'total_amount')::numeric, 0),
      auth.uid(),
      v_tenant,
      COALESCE((p_header->>'status')::quote_status, 'draft'::quote_status)
    )
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.quotes SET
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      quote_date      = COALESCE(NULLIF(p_header->>'quote_date','')::date, quote_date),
      valid_until     = COALESCE(NULLIF(p_header->>'valid_until','')::date, valid_until),
      notes           = COALESCE(NULLIF(p_header->>'notes',''), notes),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      status          = COALESCE((p_header->>'status')::quote_status, status),
      updated_at      = now()
    WHERE id = p_id AND tenant_id = v_tenant
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Quote not found or access denied';
    END IF;

    DELETE FROM public.quote_items WHERE quote_id = v_id;
  END IF;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    INSERT INTO public.quote_items (
      quote_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    SELECT
      v_id,
      (it->>'product_id')::uuid,
      NULLIF(it->>'variant_id','')::uuid,
      COALESCE((it->>'quantity')::numeric, 1),
      COALESCE((it->>'unit_price')::numeric, 0),
      COALESCE((it->>'discount_percentage')::numeric, 0),
      COALESCE((it->>'total_price')::numeric, 0),
      NULLIF(it->>'notes',''),
      v_tenant
    FROM jsonb_array_elements(p_items) it;
  END IF;

  RETURN v_id;
END $function$;
