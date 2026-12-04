-- APPLIED 2026-12-04 14:20:26 Cairo (one batch with 089a,089b,089,088,091). Smoke + regression after: ok. Rollback: supabase/pending/rollback/
-- FIX-089a (APPLIED): post_delivery_note raised 42703 on every call: it counted warnings with sync_logs columns that do not exist
-- (endpoint, tenant_id, metadata). Measured 2026-12-04 14:14 (ROLLBACK): status stayed draft, so a delivery note could never be posted through the function.
-- Now counts the rows apply_dn_stock_on_post (FIX-086) writes: table_name='delivery_notes', operation='stock_warning', record_id=p_id. Nothing else changes.
-- Independent of the app.writer flag (FIX-089). Rollback: supabase/pending/rollback/FIX-089a_rollback.sql (restores the broken original).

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
