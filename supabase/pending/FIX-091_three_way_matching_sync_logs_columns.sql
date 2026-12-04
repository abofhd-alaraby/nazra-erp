-- APPLIED 2026-12-04 14:20:26 Cairo (one batch with 089a,089b,089,088,091). Smoke + regression after: ok. Rollback: supabase/pending/rollback/
-- FIX-091 (APPLIED): compute_three_way_matching (trigger trg_pinv_matching on purchase_invoices) inserted into sync_logs columns that do not exist
-- (tenant_id, level, endpoint, message, metadata). Same defect family as FIX-086. The two warning branches (posted without any goods receipt; quantity
-- over received) raised 42703, aborting the write. Rewritten to real columns; user_id = auth.uid(), and with no user (cron/service) the warning goes to
-- RAISE WARNING because sync_logs.user_id is NOT NULL with an FK to auth.users. Matching logic is unchanged.
-- OPEN (same as FIX-086): the no-user branch is practically silent; must also reach the visible failure path when FIX-084 lands.
-- Rollback: previous body in git history (pg_get_functiondef at the parent of this commit).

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
