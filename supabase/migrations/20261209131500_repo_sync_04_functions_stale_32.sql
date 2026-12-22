-- 20261209131500_repo_sync_04_functions_stale_32.sql · sha256(lines 2..N) = a4e04b4a8e62918e365045134fa7b46ae34100be5ea85b1982c1528481be19d3
-- repo_sync 04/04 — الدوال اللي تعريفها في الريبو أقدم من المنشورة: الاتجاه حيّ → ريبو.
-- النص من pg_get_functiondef على المنشورة، حرفي، بلا أي إعادة كتابة. CREATE OR REPLACE بس.
-- الـ٣٢ المقاسة = ٢٩ هنا + ٣ مستثنيين بقرار:
--   · post_goods_receipt و prevent_posted_journal_mutation — الريبو فيهم أحدث (ملف منفصل).
--   · get_customer_statement — نوع الإرجاع اتغيّر (الحيّ ١٠ أعمدة · البناء ٧)،
--     و CREATE OR REPLACE مش بيغيّر نوع الإرجاع؛ محتاج DROP FUNCTION → بره قاعدة صفر DROP.
-- صفر DROP · صفر GRANT/REVOKE.

BEGIN;

CREATE OR REPLACE FUNCTION public.apply_dn_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _it record;
  _current numeric;
  _uid uuid;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

  FOR _it IN SELECT * FROM public.delivery_note_items WHERE delivery_id = NEW.id LOOP
    -- Check current stock
    SELECT COALESCE(quantity, 0) INTO _current
    FROM public.product_stock
    WHERE product_id = _it.product_id
      AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND warehouse_id = NEW.warehouse_id;

    -- Warn if would go negative
    IF COALESCE(_current, 0) < _it.delivered_qty THEN
      _uid := COALESCE(NEW.posted_by, NEW.created_by, auth.uid());
      IF _uid IS NOT NULL THEN
        INSERT INTO public.sync_logs (user_id, table_name, operation, record_id, status, error_message)
        VALUES (
          _uid, 'delivery_notes', 'stock_warning', NEW.id, 'warning',
          'Stock would go negative for product ' || _it.product_id::text
            || ' (DN ' || NEW.delivery_number || ', warehouse ' || NEW.warehouse_id::text
            || ', requested ' || _it.delivered_qty::text || ', available ' || COALESCE(_current, 0)::text
            || ', deficit ' || (_it.delivered_qty - COALESCE(_current, 0))::text || ')'
        );
      ELSE
        -- sync_logs.user_id is NOT NULL and has a foreign key to auth.users, so a placeholder id (for example the
        -- delivery note id) would fail the FK and abort the post. With no user known the warning goes to the
        -- server log instead; the post itself must never fail because of a warning.
        RAISE WARNING 'Stock would go negative for product % (DN %, requested %, available %)',
          _it.product_id, NEW.delivery_number, _it.delivered_qty, COALESCE(_current, 0);
      END IF;
    END IF;

    -- Insert stock movement (out)
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'out', _it.delivered_qty,
       'delivery_note', NEW.id,
       'DN ' || NEW.delivery_number, NEW.posted_by);

    -- Decrement product_stock (allow negative)
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, -_it.delivered_qty, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity - _it.delivered_qty, updated_at = now();
  END LOOP;

  RETURN NEW;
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

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then
    return false;
  end if;

  _tenant := public.get_current_tenant();

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    return true;
  end if;

  -- 1) the user's own ceiling wins, whether it is higher or lower than the role's
  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  limit 1;
  _has_override := found;

  if _has_override then
    _max_amount := case _norm
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      else _o_disc
    end;
    if _max_amount is not null then
      return _value <= _max_amount;   -- 0 means nothing above zero passes
    end if;
  end if;

  -- 2) otherwise the role's ceiling, exactly as before
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and (_tenant is null or tenant_id = _tenant)
  order by created_at desc
  limit 1;

  if _role_id is null then
    return true;
  end if;

  select
    case _norm
      when 'invoice'  then max_invoice_amount
      when 'credit'   then max_credit_limit
      when 'discount' then max_discount_percentage
    end
  into _max_amount
  from public.role_limits
  where role_id = _role_id and (_tenant is null or tenant_id = _tenant)
  limit 1;

  if _max_amount is null or _max_amount = 0 then
    return true;
  end if;

  return _value <= _max_amount;
end;
$function$;

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _role_id uuid;
  _max_value numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _has_override boolean := false;
begin
  if auth.uid() is not null and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into _o_inv, _o_cred, _o_disc
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;
  _has_override := found;

  if _has_override then
    _max_value := case _limit_type
      when 'invoice'  then _o_inv
      when 'credit'   then _o_cred
      when 'discount' then _o_disc
      else null
    end;
    if _max_value is not null then
      return _amount <= _max_value;
    end if;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is null then return true; end if;

  select
    case _limit_type
      when 'discount' then max_discount_percentage
      when 'credit'   then max_credit_limit
      when 'invoice'  then max_invoice_amount
      else null
    end
  into _max_value
  from public.role_limits
  where role_id = _role_id and tenant_id = _tenant
  limit 1;

  if _max_value is null or _max_value = 0 then return true; end if;
  return _amount <= _max_value;
end;
$function$;

CREATE OR REPLACE FUNCTION public.check_rate_limit(_user_id uuid, _endpoint text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    _config RECORD;
    _current RECORD;
    _now TIMESTAMPTZ := clock_timestamp();
    _tokens_to_add INTEGER;
    _new_tokens INTEGER;
    _tenant uuid;
BEGIN
    IF _user_id IS NULL THEN RAISE EXCEPTION 'RATE_LIMIT_NO_USER' USING ERRCODE = 'P0001'; END IF;

    SELECT * INTO _config FROM rate_limit_config
     WHERE endpoint = _endpoint AND is_active = true
     ORDER BY tier = 'default' ASC LIMIT 1;
    -- Fail closed: an endpoint with no active config, or a config with a zero/negative limit or window, is a setup error (edge functions answer 503).
    IF NOT FOUND THEN RAISE EXCEPTION 'RATE_LIMIT_ENDPOINT_NOT_CONFIGURED: %', _endpoint USING ERRCODE = 'P0001'; END IF;
    IF COALESCE(_config.max_requests, 0) <= 0 OR COALESCE(_config.window_seconds, 0) <= 0 THEN
        RAISE EXCEPTION 'RATE_LIMIT_CONFIG_INVALID: %', _endpoint USING ERRCODE = 'P0001';
    END IF;

    -- Concurrency: unique index rate_limits_user_id_endpoint_key (user_id, endpoint) exists (measured). Two first requests: one inserts, the other
    -- does nothing, then both lock the single row with FOR UPDATE and consume in turn.
    SELECT ut.tenant_id INTO _tenant FROM public.user_tenants ut
     WHERE ut.user_id = _user_id AND ut.is_default = true LIMIT 1;
    INSERT INTO rate_limits (user_id, tenant_id, endpoint, tokens_remaining, last_refill)
    VALUES (_user_id, _tenant, _endpoint, _config.max_requests, _now)
    ON CONFLICT (user_id, endpoint) DO NOTHING;

    SELECT * INTO _current FROM rate_limits WHERE user_id = _user_id AND endpoint = _endpoint FOR UPDATE;

    _tokens_to_add := FLOOR(EXTRACT(EPOCH FROM (_now - _current.last_refill)) / _config.window_seconds * _config.max_requests);
    _new_tokens := LEAST(_config.max_requests, _current.tokens_remaining + GREATEST(_tokens_to_add, 0));
    IF _new_tokens <= 0 THEN RETURN false; END IF;

    UPDATE rate_limits
       SET tokens_remaining = _new_tokens - 1,
           last_refill = CASE WHEN _tokens_to_add > 0 THEN _now ELSE last_refill END
     WHERE user_id = _user_id AND endpoint = _endpoint;
    RETURN true;
END $function$;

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

CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp)))::integer AS days,
      (i.total_amount - COALESCE(i.paid_amount, 0)) AS outstanding
    FROM invoices i
    WHERE i.customer_id = _customer_id
      AND i.payment_status IN ('pending', 'partial')
      AND public.is_approved_invoice(status, approval_status)
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_balance_discrepancies()
 RETURNS TABLE(customer_id uuid, customer_name text, opening_balance numeric, invoiced_total numeric, paid_total numeric, credit_notes_total numeric, expected_balance numeric, recorded_balance numeric, discrepancy numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT x.*, x.expected_balance - x.recorded_balance FROM (
    SELECT c.id, c.name, c.opening_balance,
      COALESCE((SELECT SUM(i.total_amount) FROM invoices i
                 WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)),0),
      COALESCE((SELECT SUM(p.amount) FROM payments p
                  JOIN invoices i ON i.id = p.invoice_id
                 WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)),0),
      COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.opening_balance
        + COALESCE((SELECT SUM(i.total_amount) FROM invoices i
                     WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                       AND public.is_approved_invoice(i.status, i.approval_status)),0)
        - COALESCE((SELECT SUM(p.amount) FROM payments p
                      JOIN invoices i ON i.id = p.invoice_id
                     WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                       AND public.is_approved_invoice(i.status, i.approval_status)),0)
        - COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.current_balance
    FROM customers c) x(id, name, opening_balance, invoiced_total, paid_total, credit_notes_total, expected_balance, recorded_balance)
  WHERE abs(x.expected_balance - x.recorded_balance) > 0.005;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_chart_data(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _monthly_data jsonb;
  _top_products jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Monthly totals (invoices & payments) for chart rendering
  SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.month), '[]'::jsonb)
  INTO _monthly_data
  FROM (
    SELECT
      TO_CHAR(d.month, 'YYYY-MM') AS month,
      COALESCE(inv.total, 0) AS invoice_total,
      COALESCE(inv.cnt, 0) AS invoice_count,
      COALESCE(pay.total, 0) AS payment_total,
      COALESCE(pay.cnt, 0) AS payment_count
    FROM (
      SELECT DISTINCT DATE_TRUNC('month', created_at) AS month
      FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status)
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM payments WHERE customer_id = _customer_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status)
      GROUP BY 1
    ) inv ON inv.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM payments WHERE customer_id = _customer_id
      GROUP BY 1
    ) pay ON pay.month = d.month
    ORDER BY d.month DESC
    LIMIT 24
  ) m;

  -- Top products by revenue
  SELECT COALESCE(jsonb_agg(row_to_json(tp) ORDER BY tp.total_revenue DESC), '[]'::jsonb)
  INTO _top_products
  FROM (
    SELECT
      p.name AS product_name,
      SUM(ii.quantity) AS total_quantity,
      SUM(ii.total_price) AS total_revenue
    FROM invoice_items ii
    JOIN invoices i ON i.id = ii.invoice_id
    JOIN products p ON p.id = ii.product_id
    WHERE i.customer_id = _customer_id AND public.is_approved_invoice(i.status, i.approval_status)
    GROUP BY p.id, p.name
    ORDER BY total_revenue DESC
    LIMIT 10
  ) tp;

  RETURN jsonb_build_object(
    'monthly_data', _monthly_data,
    'top_products', _top_products
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_financial_summary(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _total_credit_notes numeric;
  _invoice_count integer;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _invoice_count
  FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status);

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM payments WHERE customer_id = _customer_id;

  -- Total credit notes
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_credit_notes
  FROM credit_notes WHERE customer_id = _customer_id AND status != 'cancelled';

  -- DSO: Average days between due_date and last payment date for paid invoices
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_credit_notes', _total_credit_notes,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'invoice_count', _invoice_count,
    'avg_invoice_value', CASE WHEN _invoice_count > 0 THEN ROUND((_total_purchases / _invoice_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso,
    'clv', _total_purchases - _total_credit_notes
  ) INTO _result;

  RETURN _result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_health_score(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _payment_terms_days integer;
  _total_invoiced numeric;
  _total_paid numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _total_outstanding numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get customer basics
  SELECT credit_limit, current_balance, COALESCE(payment_terms_days, 30)
  INTO _credit_limit, _current_balance, _payment_terms_days
  FROM customers WHERE id = _customer_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Customer not found');
  END IF;

  -- Total invoiced & paid
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_invoiced FROM invoices WHERE customer_id = _customer_id;
  SELECT COALESCE(SUM(amount), 0) INTO _total_paid FROM payments WHERE customer_id = _customer_id;
  _total_outstanding := _total_invoiced - _total_paid;

  -- Credit usage score (30% weight)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بوقف البيع الآجل');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    -- No credit limit set
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30% weight)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND public.is_approved_invoice(status, approval_status)
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  IF _dso IS NOT NULL THEN
    IF _dso > _payment_terms_days * 2 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط السداد ضعف المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'تأخر في السداد عن المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days * 0.5 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (40% weight) - ratio of 90+ day debt
  SELECT COALESCE(SUM(i.total_amount - COALESCE(i.paid_amount, 0)), 0)
  INTO _overdue_90_amount
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status IN ('pending', 'partial')
    AND public.is_approved_invoice(status, approval_status)
    AND EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp))) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من الديون متأخرة +90 يوم — يُنصح بالتحويل لنقدي فقط');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'ديون متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Weighted final score
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.4));

  -- Grade
  _grade := CASE
    WHEN _final_score >= 80 THEN 'excellent'
    WHEN _final_score >= 60 THEN 'good'
    WHEN _final_score >= 40 THEN 'warning'
    ELSE 'critical'
  END;

  RETURN jsonb_build_object(
    'score', _final_score,
    'grade', _grade,
    'credit_score', _credit_score,
    'dso_score', _dso_score,
    'aging_score', _aging_score,
    'dso', _dso,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_stats()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total', count(*),
    'individuals', count(*) FILTER (WHERE customer_type = 'individual'),
    'companies', count(*) FILTER (WHERE customer_type = 'company'),
    'farms', count(*) FILTER (WHERE customer_type = 'farm'),
    'vip', count(*) FILTER (WHERE vip_level <> 'regular'),
    'active', count(*) FILTER (WHERE is_active),
    'inactive', count(*) FILTER (WHERE NOT is_active),
    'total_balance', COALESCE(sum(current_balance), 0),
    'debtors', count(*) FILTER (WHERE current_balance > 0)
  )
  FROM public.customers
  WHERE tenant_id = get_current_tenant();
$function$;

CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_customers bigint;
  v_products bigint;
  v_invoices bigint;
  v_quotations bigint;
  v_current_period bigint;
  v_previous_period bigint;
  v_monthly jsonb;
  v_today_revenue numeric;
  v_mtd_revenue numeric;
  v_outstanding_ar numeric;
  v_overdue_ar numeric;
  v_cash_balance numeric;
  v_pending_approvals bigint;
  v_dso numeric;
  v_credit_sales_90 numeric;
  v_gross_margin_value numeric;
  v_gross_margin_pct numeric;
  v_thirty timestamptz := now() - interval '30 days';
  v_sixty timestamptz := now() - interval '60 days';
  v_ninety timestamptz := now() - interval '90 days';
  v_six_months_start timestamptz := date_trunc('month', now() - interval '5 months');
  v_today_start timestamptz := date_trunc('day', now());
  v_month_start timestamptz := date_trunc('month', now());
BEGIN
  v_tenant := public.get_user_tenant_id(auth.uid());
  IF v_tenant IS NULL THEN
    RETURN jsonb_build_object('error', 'no_tenant');
  END IF;

  SELECT customers_count, products_count, invoices_count, quotations_count
    INTO v_customers, v_products, v_invoices, v_quotations
  FROM public.mv_dashboard_counts WHERE tenant_id = v_tenant;

  IF v_customers IS NULL THEN
    SELECT COUNT(*) INTO v_customers FROM customers WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_products  FROM products  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_invoices  FROM invoices  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_quotations FROM quotations WHERE tenant_id = v_tenant;
  END IF;

  SELECT COUNT(*) INTO v_current_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_thirty;
  SELECT COUNT(*) INTO v_previous_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_sixty AND created_at < v_thirty;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('month', to_char(month_start, 'YYYY-MM'), 'sales', total_sales) ORDER BY month_start), '[]'::jsonb)
  INTO v_monthly
  FROM (
    SELECT date_trunc('month', created_at) AS month_start, COALESCE(SUM(total_amount), 0)::numeric AS total_sales
    FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_six_months_start AND public.is_approved_invoice(status, approval_status)
    GROUP BY date_trunc('month', created_at)
  ) m;

  SELECT COALESCE(SUM(total_amount), 0) INTO v_today_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_today_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(total_amount), 0) INTO v_mtd_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_month_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_outstanding_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_overdue_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND due_date IS NOT NULL AND due_date < CURRENT_DATE AND public.is_approved_invoice(status, approval_status);
  -- Cash balance comes from the ledger (cash 1110 + banks 1120), which every
  -- payment and receipt already posts to. cash_registers stays as a fallback
  -- for tenants that keep registers instead of ledger postings.
  SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
  FROM chart_of_accounts WHERE tenant_id = v_tenant AND code IN ('1110', '1120');
  IF v_cash_balance = 0 THEN
    SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
    FROM cash_registers WHERE tenant_id = v_tenant AND is_active = true;
  END IF;
  SELECT COUNT(*) INTO v_pending_approvals FROM invoices WHERE tenant_id = v_tenant AND approval_status = 'pending';
  SELECT COALESCE(SUM(total_amount), 0) INTO v_credit_sales_90 FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_ninety AND public.is_approved_invoice(status, approval_status);

  v_dso := CASE WHEN v_credit_sales_90 > 0 THEN ROUND((v_outstanding_ar / v_credit_sales_90 * 90)::numeric, 1) ELSE 0 END;

  SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0) INTO v_gross_margin_value
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN products p ON p.id = ii.product_id
  WHERE inv.tenant_id = v_tenant AND inv.created_at >= v_month_start AND public.is_approved_invoice(inv.status, inv.approval_status);

  v_gross_margin_pct := CASE WHEN v_mtd_revenue > 0 THEN ROUND((v_gross_margin_value / v_mtd_revenue * 100)::numeric, 1) ELSE 0 END;

  RETURN jsonb_build_object(
    'customers_count', v_customers, 'products_count', v_products,
    'invoices_count', v_invoices, 'quotations_count', v_quotations,
    'current_period_invoices', v_current_period, 'previous_period_invoices', v_previous_period,
    'monthly_sales', v_monthly, 'today_revenue', v_today_revenue, 'mtd_revenue', v_mtd_revenue,
    'outstanding_ar', v_outstanding_ar, 'overdue_ar', v_overdue_ar,
    'cash_balance', v_cash_balance, 'pending_approvals', v_pending_approvals,
    'dso_days', v_dso, 'gross_margin_value', ROUND(v_gross_margin_value::numeric, 2),
    'gross_margin_pct', v_gross_margin_pct
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_monthly_sales_decline()
 RETURNS TABLE(customer_id uuid, customer_name text, customer_phone text, recent_sales numeric, previous_sales numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH window_invoices AS (
    SELECT i.customer_id, i.total_amount,
      CASE WHEN i.created_at >= now() - interval '30 days' THEN 'recent' ELSE 'previous' END AS bucket
    FROM public.invoices i
    WHERE i.created_at >= now() - interval '60 days'
      AND i.tenant_id = public.get_current_tenant()
      AND public.is_approved_invoice(i.status, i.approval_status)
  )
  SELECT c.id, c.name, c.phone,
    COALESCE(SUM(CASE WHEN wi.bucket = 'recent' THEN wi.total_amount END), 0)::numeric,
    COALESCE(SUM(CASE WHEN wi.bucket = 'previous' THEN wi.total_amount END), 0)::numeric
  FROM window_invoices wi
  JOIN public.customers c ON c.id = wi.customer_id
  GROUP BY c.id, c.name, c.phone
  HAVING COALESCE(SUM(CASE WHEN wi.bucket = 'previous' THEN wi.total_amount END), 0) > 0;
$function$;

CREATE OR REPLACE FUNCTION public.get_platform_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result jsonb;
BEGIN
  IF NOT is_platform_admin() THEN
    RAISE EXCEPTION 'Access denied: not a platform admin';
  END IF;

  SELECT jsonb_build_object(
    'total_tenants', (SELECT COUNT(*) FROM public.tenants),
    'active_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = true),
    'suspended_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = false),
    'total_users', (SELECT COUNT(*) FROM public.profiles),
    'basic_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'basic'),
    'professional_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'professional'),
    'enterprise_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'enterprise'),
    'monthly_invoices', (SELECT COUNT(*) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status)),
    'monthly_revenue', (SELECT COALESCE(SUM(total_amount), 0) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status))
  ) INTO result;

  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_unpaid_invoices_summary()
 RETURNS TABLE(total_unpaid numeric, invoice_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT
    COALESCE(SUM(total_amount - COALESCE(paid_amount, 0)), 0)::numeric,
    COUNT(*)::bigint
  FROM public.invoices
  WHERE payment_status <> 'paid'
    AND tenant_id = public.get_current_tenant()
    AND public.is_approved_invoice(status, approval_status);
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  tid uuid;
  tname text;
  tslug text;
  created_tenant boolean := false;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;
  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
    created_tenant := true;
  END IF;
  -- Least privilege: only the account that just created its own tenant becomes admin.
  -- Anyone joining an existing tenant starts on a view-only custom role and an admin must promote them.
  INSERT INTO public.user_roles (user_id, role, tenant_id, custom_role_id)
    SELECT NEW.id,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN 'admin'::public.app_role ELSE 'sales'::public.app_role END,
           tid,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN NULL
                ELSE (SELECT id FROM public.custom_roles WHERE name = 'مشاهد' LIMIT 1) END
    WHERE NOT EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = NEW.id);
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.next_doc_number(_tenant_id uuid, _prefix text, _doc_year integer DEFAULT (EXTRACT(year FROM now()))::integer, _width integer DEFAULT 5)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_next  bigint;
  v_actor uuid := auth.uid();
begin
  if _tenant_id is null then
    raise exception 'next_doc_number: tenant_id is required' using errcode = '22023';
  end if;
  -- Caller must belong to the tenant it asks a number for. auth.uid() is null for
  -- service_role / postgres / jobs without a user JWT, which are trusted callers.
  -- Membership test is the same one save_user_permission_changes uses (user_tenants or user_roles).
  if v_actor is not null
     and not exists (select 1 from public.user_tenants ut where ut.user_id = v_actor and ut.tenant_id = _tenant_id)
     and not exists (select 1 from public.user_roles  ur where ur.user_id = v_actor and ur.tenant_id = _tenant_id)
  then
    raise exception 'next_doc_number: caller is not a member of tenant %', _tenant_id using errcode = '42501';
  end if;
  if _prefix is null or _prefix !~ '^[A-Z]{2,6}$' then
    raise exception 'next_doc_number: invalid prefix %', _prefix using errcode = '22023';
  end if;
  if _doc_year is null or _doc_year not between 2000 and 2999 then
    raise exception 'next_doc_number: invalid year %', _doc_year using errcode = '22023';
  end if;
  if _width is null or _width not between 1 and 12 then
    raise exception 'next_doc_number: invalid width %', _width using errcode = '22023';
  end if;

  -- One statement, one row lock on (tenant_id, prefix, doc_year). A concurrent
  -- caller for the same tenant waits on that row for the duration of its
  -- transaction and then gets the next value. Different tenants never wait on
  -- each other.
  insert into public.document_counters as c (tenant_id, prefix, doc_year, last_value, updated_at)
  values (_tenant_id, _prefix, _doc_year, 1, now())
  on conflict on constraint document_counters_pkey do update
    set last_value = c.last_value + 1,
        updated_at = now()
  returning c.last_value into v_next;

  return _prefix || '-' || _doc_year::text || '-' || lpad(v_next::text, _width, '0');
end;
$function$;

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
  v_rows int := 0;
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

  IF p_source_type IS NULL OR p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_INVALID: مصدر المستند ناقص (type=%, id=%)', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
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
      IF v_line->>'amount' IS NULL THEN
        RAISE EXCEPTION 'AMOUNT_MISSING: سطر من غير مبلغ — لا يُرحَّل مستند بسطر ناقص'
          USING ERRCODE = 'check_violation';
      END IF;
      v_amount := round((v_line->>'amount')::numeric, 2);
      IF v_amount < 0 THEN
        RAISE EXCEPTION 'AMOUNT_NEGATIVE: سطر بمبلغ سالب (%) — لا يُرحَّل مستند بمبلغ سالب', v_amount
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_amount = 0 THEN CONTINUE; END IF;

      v_side := lower(v_line->>'side');
      IF v_side IS NULL OR v_side NOT IN ('debit','credit') THEN
        RAISE EXCEPTION 'SIDE_INVALID: سطر بجهة غير debit/credit (%) — لا يُرحَّل مستند بجهة غير معروفة', COALESCE(v_side,'NULL')
          USING ERRCODE = 'check_violation';
      END IF;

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
      v_rows := v_rows + 1;

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF v_rows = 0 THEN
      RAISE EXCEPTION 'EMPTY_JOURNAL: قيد بلا سطور — لا يُرحَّل مستند بلا مبلغ'
        USING ERRCODE = 'check_violation';
    END IF;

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

CREATE OR REPLACE FUNCTION public.recompute_customer_balance(p_customer_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
BEGIN
  IF p_customer_id IS NULL THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT c.opening_balance
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                    WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                     JOIN public.invoices i ON i.id = p.invoice_id
                    WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                    WHERE n.customer_id = c.id AND n.status = 'confirmed'),0)
    INTO v FROM public.customers c WHERE c.id = p_customer_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.customers SET current_balance = v WHERE id = p_customer_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $function$;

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

COMMIT;
