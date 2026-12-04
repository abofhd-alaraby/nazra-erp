-- FIX-087 (APPLIED 2026-12-04 14:11:42 Cairo; file content as of the commit that follows this note; kept in pending/ only as the record): save_invoice_with_items / save_quotation_with_items state check + header field policy.
-- Replaces the earlier FIX-079c (which used public._has_posted_journal: blind to service_role). Uses private.has_posted_journal.
-- Measured 2026-12-04 (ROLLBACK): a sales user saved an invoice with status=completed, payment_status=paid, paid_amount=total,
-- created_by=admin; replaced the lines of posted-journal invoice e1e3 (quantity 99, total 0).
--
-- 1. State check (hard, applies to every caller): the stored row is read FOR UPDATE (tenant-scoped).
--      invoices: refused when status IN ('completed','cancelled') or private.has_posted_journal('invoice', id).
--      quotes:   refused when status = 'converted'.
--    'approved' stays editable (owner decision, FIX-079b). 'cancelled' is added here: DECISION FOR OWNER, remove if edits of cancelled invoices are wanted.
--    Error: POSTED_DOCUMENT_FROZEN (23514).
-- 2. Header field policy, equal-or-reject (partner spec 00): fields owned by the server are never taken from the payload.
--      invoice create : status in (draft,pending) from caller else 'pending'; payment_status='pending'; paid_amount=0; created_by=auth.uid().
--      invoice update : status may only move to draft/pending (what the form sends today); payment_status, paid_amount, created_by untouched.
--      quote create   : status='draft' (or 'sent' if the caller sends it). quote update: status only draft/sent; 'converted' never from here (convert_quote_to_order only).
--    A different value is ignored and written to private.security_events while private.field_policy_phase() = 'observe'.
--    Switching to rejection (FIELD_NOT_ALLOWED, 42501) = one change of that function, after the form stops sending the fields.
--    The current form (InvoiceFormDialog) sends status='pending', payment_status='pending', created_by=self: all equal, so nothing breaks.
-- 3. Totals: NOT recomputed here (tax model unmeasured). Only logged: header total vs subtotal-discount+tax, and header subtotal vs sum of item total_price.
--    Item total_price still comes from the payload: OPEN (spec section 3).
-- Not touched: frozen guard family, public._has_posted_journal, trg_prevent_approved_invoice_mutation.
-- Rollback: restore the two function bodies from FIX-079c-less originals (pg_get_functiondef saved in git history at commit 404de6d6 parent) and DROP the private objects.

CREATE TABLE IF NOT EXISTS private.security_events (
  id bigserial PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  kind text NOT NULL,
  fn text,
  field text,
  sent text,
  server_value text,
  user_id uuid,
  tenant_id uuid,
  doc_id uuid
);
REVOKE ALL ON private.security_events FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.field_policy_phase() RETURNS text
LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $$ SELECT 'observe'::text $$;

CREATE OR REPLACE FUNCTION private.enforce_field(p_fn text, p_field text, p_sent text, p_server text, p_tenant uuid, p_doc uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
  IF p_sent IS NULL OR p_sent IS NOT DISTINCT FROM p_server THEN RETURN; END IF;
  INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
  VALUES ('field_ignored', p_fn, p_field, p_sent, p_server, auth.uid(), p_tenant, p_doc);
  IF private.field_policy_phase() = 'reject' THEN
    RAISE EXCEPTION 'FIELD_NOT_ALLOWED: %', p_field USING ERRCODE = '42501';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION private.log_totals_mismatch(p_fn text, p_hdr jsonb, p_items jsonb, p_tenant uuid, p_doc uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE s numeric; h numeric;
BEGIN
  IF p_hdr ? 'total_amount' AND (p_hdr ? 'subtotal') THEN
    h := (p_hdr->>'subtotal')::numeric - COALESCE((p_hdr->>'discount_amount')::numeric,0) + COALESCE((p_hdr->>'tax_amount')::numeric,0);
    IF abs(h - (p_hdr->>'total_amount')::numeric) > 0.01 THEN
      INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
      VALUES ('total_mismatch', p_fn, 'total_amount', p_hdr->>'total_amount', h::text, auth.uid(), p_tenant, p_doc);
    END IF;
  END IF;
  IF jsonb_typeof(p_items)='array' AND p_hdr ? 'subtotal' THEN
    SELECT COALESCE(sum((it->>'total_price')::numeric),0) INTO s FROM jsonb_array_elements(p_items) it;
    IF abs(s - (p_hdr->>'subtotal')::numeric) > 0.01 THEN
      INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
      VALUES ('subtotal_mismatch', p_fn, 'subtotal', p_hdr->>'subtotal', s::text, auth.uid(), p_tenant, p_doc);
    END IF;
  END IF;
END $$;
REVOKE ALL ON FUNCTION private.enforce_field(text,text,text,text,uuid,uuid), private.log_totals_mismatch(text,jsonb,jsonb,uuid,uuid), private.field_policy_phase() FROM PUBLIC, anon, authenticated;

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
  v_status document_status;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text INTO v_stored_status FROM public.invoices WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found or access denied'; END IF;
    IF v_stored_status IN ('completed','cancelled') OR private.has_posted_journal('invoice', p_id) THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: invoices % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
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
      'pending'::payment_status,
      COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method),
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      COALESCE((p_header->>'total_amount')::numeric, 0),
      0,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant
    )
    RETURNING id INTO v_id;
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
  v_stored_status text;
  v_status quote_status;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text INTO v_stored_status FROM public.quotes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Quote not found or access denied'; END IF;
    IF v_stored_status = 'converted' THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: quotes % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- header field policy: the caller may only choose draft/sent; 'converted' belongs to convert_quote_to_order
  v_status := CASE WHEN p_header->>'status' IN ('draft','sent') THEN (p_header->>'status')::quote_status ELSE NULL END;
  PERFORM private.enforce_field('save_quotation_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','sent') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_quotation_with_items', p_header, p_items, v_tenant, p_id);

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
      COALESCE(CASE WHEN v_status = 'sent' THEN v_status END, 'draft'::quote_status)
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
      status          = COALESCE(v_status, status),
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
