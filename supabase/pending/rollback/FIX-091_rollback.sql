-- Rollback of FIX-091: original compute_three_way_matching body (live, 2026-12-04 14:20 Cairo, before application). NOTE: two branches raise 42703.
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

    INSERT INTO public.sync_logs (tenant_id, level, endpoint, message, metadata)
    VALUES (NEW.tenant_id, 'warning', 'three_way_matching',
            'Purchase invoice posted without any goods receipt',
            jsonb_build_object('invoice_id', NEW.id, 'invoice_number', NEW.invoice_number, 'po_id', NEW.purchase_order_id));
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
    INSERT INTO public.sync_logs (tenant_id, level, endpoint, message, metadata)
    VALUES (NEW.tenant_id, 'warning', 'three_way_matching',
            'Invoice quantity exceeds received quantity',
            jsonb_build_object('invoice_id', NEW.id, 'invoice_number', NEW.invoice_number));
  ELSIF _under THEN
    NEW.matching_status := 'under_received';
    NEW.approval_required := false;
  ELSE
    NEW.matching_status := 'matched';
    NEW.approval_required := false;
  END IF;

  RETURN NEW;
END $function$;
