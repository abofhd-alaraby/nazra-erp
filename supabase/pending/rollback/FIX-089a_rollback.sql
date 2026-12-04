-- Rollback of FIX-089a: original post_delivery_note body (live, 2026-12-04 14:20 Cairo, before application). NOTE: this body raises 42703 on every call.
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
  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE endpoint = 'delivery_note_post'
    AND tenant_id = _tenant
    AND created_at > now() - interval '5 seconds'
    AND metadata->>'delivery_id' = p_id::text;

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count, 'stock_warnings', _warnings);
END $function$;
