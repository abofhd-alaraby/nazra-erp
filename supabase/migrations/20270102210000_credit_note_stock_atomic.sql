-- 20270102210000_credit_note_stock_atomic.sql
-- reverse_stock_for_credit_note على البناء أقدم من المنشورة (١٧١٨ حرف مقابل ٢٤٩٤)، والفرق مش شكلي:
--   • نسخة البناء بتكتب حركة المخزون جوّه BEGIN … EXCEPTION WHEN OTHERS THEN NULL — يعني لو الحركة
--     فشلت، كمية product_stock بتكون اتزادت خلاص والحركة مش متسجلة. مخزون بلا أثر.
--   • نسخة المنشورة بتشيل الاستثناء المبتلع، وبترفض كمية غير صالحة، وبتحط حارس شركة، وبتحط created_by.
-- النص منسوخ من pg_get_functiondef على المنشورة كما هو.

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
  _qty int;
  _mv uuid;
BEGIN
  PERFORM set_config('app.writer', 'reverse_stock_for_credit_note', true);

  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  IF _cn.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  -- تغيير الحزمة (أ): حد الشركة. لو فيه هوية مستخدم لازم تطابق شركة الإشعار.
  IF auth.uid() IS NOT NULL AND _cn.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: credit_note % مش تابع لشركة المنادي', _credit_note_id
      USING ERRCODE = '42501';
  END IF;

  SELECT id INTO _wh FROM public.warehouses
  WHERE tenant_id = _cn.tenant_id AND is_active = true
  ORDER BY created_at ASC LIMIT 1;

  IF _wh IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_warehouse_for_tenant');
  END IF;

  FOR _item IN
    SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = _credit_note_id
  LOOP
    _qty := _item.quantity::int;
    -- تغيير الحزمة (أ): كمية غير صالحة مش بتتخطّى بصمت
    IF _qty IS NULL OR _qty <= 0 THEN
      RETURN jsonb_build_object('success', false, 'error', 'INVALID_QUANTITY',
        'product_id', _item.product_id, 'quantity', _item.quantity);
    END IF;

    INSERT INTO public.product_stock (product_id, variant_id, warehouse_id, quantity, tenant_id)
    VALUES (_item.product_id, _item.variant_id, _wh, _qty, _cn.tenant_id)
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

    -- تغيير الحزمة (أ): مفيش EXCEPTION WHEN OTHERS حوالين الحركة. الكمية والحركة مع بعض أو ولا حاجة.
    INSERT INTO public.stock_movements (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES (_cn.tenant_id, _item.product_id, _item.variant_id, _wh, 'in', _qty, 'credit_note', _credit_note_id,
            'مرتجع رقم: ' || _cn.credit_note_number, auth.uid())
    RETURNING id INTO _mv;

    IF _mv IS NULL THEN
      RAISE EXCEPTION 'MOVEMENT_NOT_RECORDED: حركة المخزون مااتسجلتش للمنتج %', _item.product_id
        USING ERRCODE = 'P0001';
    END IF;

    _count := _count + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'items_returned', _count, 'warehouse_id', _wh);
END;
$function$

;
revoke all on function public.reverse_stock_for_credit_note(uuid) from public;
revoke all on function public.reverse_stock_for_credit_note(uuid) from anon, authenticated;
