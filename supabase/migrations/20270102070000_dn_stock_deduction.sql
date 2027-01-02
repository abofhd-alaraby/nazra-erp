-- 20270102070000 · إذن التسليم: الخصم بـUPDATE مقفول، ورفض صريح لو الرصيد مش كفاية
--
-- العيب (مقاس على بناء من 83a668ff): apply_dn_stock_on_post بتعمل
--   INSERT INTO product_stock (..., quantity = -delivered_qty)
--   ON CONFLICT (...) DO UPDATE SET quantity = quantity - delivered_qty
-- وتريجر nz_stock_guard (BEFORE INSERT OR UPDATE) بيرفض أي كمية سالبة،
-- وبيتفحص قبل ما ON CONFLICT يحوّل الإدخال لتحديث. فالنتيجة إن كل إذن تسليم
-- بيفشل بـSTOCK_NEGATIVE «المتاح 0» حتى لما الصف موجود ورصيده ٥ — الصرف
-- متوقف تمامًا، والرسالة بتقول المتاح صفر وهو مش صفر.
--
-- الإصلاح: قفل الصف بـFOR UPDATE، ورفض صريح STOCK_NOT_AVAILABLE لو الرصيد
-- مش كفاية، وخصم بـUPDATE على الصف المقفول. مفيش INSERT سالب، والحارس
-- ما اتلمسش، وتصميم المخزون ما اتغيّرش.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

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
    -- الرصيد بيتقفل ويتخصم بـUPDATE مش بـINSERT سالب.
    -- السبب: nz_stock_guard BEFORE INSERT على product_stock بيمنع أي كمية سالبة،
    -- وبيتفحص قبل ما ON CONFLICT يشتغل — فالـINSERT بالسالب كان بيترفض دايمًا
    -- برسالة STOCK_NEGATIVE «المتاح 0» حتى لو الصف موجود ورصيده كفاية.
    SELECT COALESCE(quantity, 0) INTO _current
    FROM public.product_stock
    WHERE product_id = _it.product_id
      AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND warehouse_id = NEW.warehouse_id
    FOR UPDATE;

    IF COALESCE(_current, 0) < _it.delivered_qty THEN
      -- صرف بلا رصيد بيفشل. التحذير في لوج حد مايقراهش مش ضابط، والصف السالب
      -- ممنوع بالحارس أصلًا — فالتوقّف هنا هو السلوك الوحيد اللي بيسيب البيانات سليمة.
      RAISE EXCEPTION 'STOCK_NOT_AVAILABLE: الصنف % في مخزن % — المطلوب صرف % والمتاح %',
        _it.product_id, NEW.warehouse_id, _it.delivered_qty, COALESCE(_current, 0)
        USING ERRCODE = 'NZ005';
    END IF;

    UPDATE public.product_stock
       SET quantity = quantity - _it.delivered_qty, updated_at = now()
     WHERE product_id = _it.product_id
       AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND warehouse_id = NEW.warehouse_id;

    -- حركة الصرف بتتسجل بعد ما الرصيد يتأكد — مش قبله.
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'out', _it.delivered_qty,
       'delivery_note', NEW.id,
       'DN ' || NEW.delivery_number, NEW.posted_by);
  END LOOP;

  RETURN NEW;
END $function$
