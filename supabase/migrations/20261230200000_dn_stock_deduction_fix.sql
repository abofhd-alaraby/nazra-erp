-- 20261230200000 · خصم رصيد المخزون في إذن التسليم
--
-- المشكلة: كاتب الإذن كان بيعمل upsert على product_stock بالقيمة السالبة جوه
-- VALUES. الحارس trg_nz_stock_guard (BEFORE INSERT) بيرفض NEW.quantity < 0
-- قبل ما ON CONFLICT يتصرف، فالترحيل بيرمي STOCK_NEGATIVE ورسالته «المتاح 0»
-- حتى لما الصف موجود ورصيده كافي. يعني أي إذن تسليم كان بيفشل.
--
-- الحل: خصم من الرصيد القائم بـUPDATE، وقفل الصف من الـUPDATE نفسه، ورفض
-- صريح STOCK_NOT_AVAILABLE بالصنف والمتاح لو الرصيد مش كافي. مفيش إدخال سالب،
-- والحارس زي ما هو.
--
-- الهاتفيكس ده مستقل عن شغل التكلفة: الحركة بتتكتب زي ما كانت على main، من
-- غير unit_cost. تكلفة الوحدة على حركة الإذن بتيجي في ميجريشن تانية.
--
-- لا BEGIN/COMMIT هنا: الرانر هو اللي بيفتح المعاملة ويقفلها.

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
  _want_total numeric;
  _chk record;
  _detail text;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

  -- فحص كفاية الرصيد للمستند كوحدة قبل أي خصم: إجمالي كل سطر لنفس الصنف
  -- مقابل الرصيد وقت بداية الترحيل. الرسالة بتقول إجمالي المستند مش السطر،
  -- والأرقام بتتقري على الرصيد قبل أي خصم.
  FOR _chk IN
    SELECT dni.product_id, dni.variant_id, SUM(dni.delivered_qty) AS want
    FROM public.delivery_note_items dni
    WHERE dni.delivery_id = NEW.id
    GROUP BY dni.product_id, dni.variant_id
  LOOP
    SELECT COALESCE(ps.quantity, 0) INTO _current
    FROM public.product_stock ps
    WHERE ps.product_id = _chk.product_id
      AND COALESCE(ps.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
          = COALESCE(_chk.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND ps.warehouse_id = NEW.warehouse_id;

    IF COALESCE(_current, 0) < _chk.want THEN
      _detail := format(
        'STOCK_NOT_AVAILABLE: الصنف «%s» في مخزن «%s» — المطلوب صرف %s والمتاح %s',
        COALESCE((SELECT p.name FROM public.products p WHERE p.id = _chk.product_id), _chk.product_id::text),
        COALESCE((SELECT w.name FROM public.warehouses w WHERE w.id = NEW.warehouse_id), NEW.warehouse_id::text),
        _chk.want, COALESCE(_current, 0));
      RAISE EXCEPTION '%', _detail USING ERRCODE = 'NT001';
    END IF;
  END LOOP;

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

    -- خصم من الرصيد القائم — مش إدخال بقيمة سالبة.
    -- الحارس trg_nz_stock_guard بيمنع NEW.quantity < 0 قبل ما ON CONFLICT يتصرف،
    -- فالإدخال السالب بيرمي STOCK_NEGATIVE حتى لما الصف موجود ورصيده كافي.
    -- الـUPDATE نفسه بياخد قفل الصف، وفي READ COMMITTED بيعيد تقييم شرط الكفاية
    -- بعد ما القفل بيتفك، فطلبين متزامنين مش بيعدّوا الاتنين.
    UPDATE public.product_stock ps
       SET quantity = ps.quantity - _it.delivered_qty,
           updated_at = now()
     WHERE ps.product_id = _it.product_id
       AND COALESCE(ps.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
           = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND ps.warehouse_id = NEW.warehouse_id
       AND ps.quantity >= _it.delivered_qty;

    IF NOT FOUND THEN
      SELECT COALESCE(quantity, 0) INTO _current
      FROM public.product_stock
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
            = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = NEW.warehouse_id;
      -- إجمالي المطلوب للمستند كله لنفس الصنف، مش كمية السطر اللي فشل:
      -- إذن فيه سطرين ٣٠+٣٠ على رصيد ٤٠ لازم يقول ٦٠ مش ٣٠.
      SELECT COALESCE(SUM(dni.delivered_qty), 0) INTO _want_total
      FROM public.delivery_note_items dni
      WHERE dni.delivery_id = NEW.id
        AND dni.product_id = _it.product_id
        AND COALESCE(dni.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
            = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid);

      _detail := '';
      IF _want_total > _it.delivered_qty THEN
        _detail := ' (السطر: ' || _it.delivered_qty::text || ')';
      END IF;

      -- SQLSTATE مخصص: post_delivery_note بيمسك P0001 ويحوّله لـjournal_failed،
      -- فالرسالة كانت بتضيع قبل ما توصل للمستخدم. الكود المختلف بيعدّي زي ما هو.
      _detail := format(
        'STOCK_NOT_AVAILABLE: الصنف «%s» في مخزن «%s» — المطلوب صرف %s%s والمتاح %s',
        COALESCE((SELECT p.name FROM public.products p WHERE p.id = _it.product_id), _it.product_id::text),
        COALESCE((SELECT w.name FROM public.warehouses w WHERE w.id = NEW.warehouse_id), NEW.warehouse_id::text),
        _want_total,
        _detail,
        COALESCE(_current, 0));

      RAISE EXCEPTION '%', _detail USING ERRCODE = 'NT001';
    END IF;
  END LOOP;

  RETURN NEW;
END $function$;
