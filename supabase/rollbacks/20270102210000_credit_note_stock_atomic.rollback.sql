-- rollback: 20270102210000_credit_note_stock_atomic
-- بيرجّع نسخة المستودع القديمة (اللي كانت على main قبل الحزمة).
CREATE OR REPLACE FUNCTION public.reverse_stock_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cn RECORD;
  _item RECORD;
  _wh uuid;
  _count int := 0;
BEGIN
  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  IF _cn.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  -- Pick first active warehouse for tenant
  SELECT id INTO _wh FROM public.warehouses
  WHERE tenant_id = _cn.tenant_id AND is_active = true
  ORDER BY created_at ASC LIMIT 1;

  IF _wh IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_warehouse_for_tenant');
  END IF;

  FOR _item IN
    SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = _credit_note_id
  LOOP
    -- Upsert product_stock (add returned quantity)
    INSERT INTO public.product_stock (product_id, variant_id, warehouse_id, quantity, tenant_id)
    VALUES (_item.product_id, _item.variant_id, _wh, _item.quantity::int, _cn.tenant_id)
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

    -- Log movement (best-effort; valid enum only)
    BEGIN
      INSERT INTO public.stock_movements (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes)
      VALUES (_cn.tenant_id, _item.product_id, _item.variant_id, _wh, 'in', _item.quantity::int, 'credit_note', _credit_note_id,
              'مرتجع رقم: ' || _cn.credit_note_number);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    _count := _count + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'items_returned', _count, 'warehouse_id', _wh);
END;
$function$

;
