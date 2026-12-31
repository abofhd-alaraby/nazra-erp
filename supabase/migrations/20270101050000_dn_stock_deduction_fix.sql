-- 20270101050000 · خصم رصيد المخزون في إذن التسليم — النسخة المدمجة
--
-- `apply_dn_stock_on_post` معرّفة في تلات أماكن:
--   #78  20261230181000  — تحذير + sync_logs + خصم في المكان، بلا DOC-01
--   #83  20261230200000  — فحص كفاية قبل أي خصم + استثناء NT001 بإجمالي المستند
--   #94  20270101030000  — تحذير + sync_logs + إدخال صفر ثم UPDATE + تخطّي DOC-01
-- #94 هي اللي بتفوز برقم الترحيل. ترقيم #83 فوقها كان هيمسح حارس DOC-01 ويرجّع
-- الخصم المزدوج — عشان كده الدمج هنا، مش ترقيم.
--
-- اللي متحفظ من #94:
--   ١) تخطّي DOC-01: لو الفاتورة المرتبطة حرّكت المخزون، الإذن مايحركش تاني.
--   ٢) تحذير sync_logs لما الرصيد هيبقى سالب (مع الـRAISE WARNING لو مفيش مستخدم).
--   ٣) إدخال صفر ثم UPDATE — الحارس trg_nz_stock_guard بيرفض الإدخال بالسالب قبل
--      ما ON CONFLICT يتصرف، فالإدخال السالب بيرمي STOCK_NEGATIVE حتى لو الصف موجود.
--
-- اللي متحفظ من #83:
--   ٤) استثناء NT001 بإجمالي الطلب للمستند كله لنفس الصنف — مش كمية السطر اللي فشل.
--      إذن فيه سطرين ٣٠+٣٠ على رصيد ٤٠ لازم يقول ٦٠ مش ٣٠.
--   ٥) فحص كفاية قبل أي خصم (المستند كوحدة)، و`IF NOT FOUND` بعد الـUPDATE كشبكة
--      أمان للتزامن — الـUPDATE نفسه بياخد قفل الصف وبيعيد تقييم الشرط.
--
-- عند التعارض: الحارس بيغلب التحذير. إذن هيخلّي الرصيد سالب بيرمي، مش بيحذّر.
-- والـSQLSTATE 'NT001' مقصود: post_delivery_note بيمسك P0001 ويحوّله لـjournal_failed،
-- فبرسالة P0001 الرسالة كانت بتضيع قبل ما توصل للمستخدم.
--
-- لا BEGIN/COMMIT هنا: الرانر هو اللي بيفتح المعاملة ويقفلها.

CREATE OR REPLACE FUNCTION public.apply_dn_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _it        record;
  _current   numeric;
  _uid       uuid;
  _want_total numeric;
  _chk       record;
  _detail    text;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

  -- ١) DOC-01 — قبل فحص الكفاية. لو الفاتورة حرّكت المخزون بالفعل، الكمية خرجت
  -- خلاص، وفحص الكفاية هنا كان هيرمي NT001 على بضاعة اتخصمت من مكانها الصح.
  IF NEW.invoice_id IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.stock_movements s
        WHERE s.reference_type = 'invoice' AND s.reference_id = NEW.invoice_id) THEN
    RAISE WARNING 'DOC-01: الإذن % اتخطى حركة المخزون — الفاتورة % حرّكتها بالفعل',
      NEW.delivery_number, NEW.invoice_id;
    RETURN NEW;
  END IF;

  -- ٥) فحص كفاية الرصيد للمستند كوحدة قبل أي خصم: إجمالي كل سطر لنفس الصنف
  -- مقابل الرصيد وقت بداية الترحيل.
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
    -- ٢) تحذير لما الرصيد هيبقى سالب — بيتسجل، ومبيوقفش الترحيل
    SELECT COALESCE(quantity, 0) INTO _current
    FROM public.product_stock
    WHERE product_id = _it.product_id
      AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND warehouse_id = NEW.warehouse_id;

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
        -- sync_logs.user_id NOT NULL ومربوط بـauth.users، فمعرّف بديل بيفشل الـFK
        -- ويوقف الترحيل. من غير مستخدم التحذير بيروح للوج السيرفر.
        RAISE WARNING 'Stock would go negative for product % (DN %, requested %, available %)',
          _it.product_id, NEW.delivery_number, _it.delivered_qty, COALESCE(_current, 0);
      END IF;
    END IF;

    -- حركة الخروج
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'out', _it.delivered_qty,
       'delivery_note', NEW.id,
       'DN ' || NEW.delivery_number, NEW.posted_by);

    -- ٣) الصف بصفر لو مش موجود، وبعدها UPDATE هو اللي بيخصم.
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 0, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO NOTHING;

    UPDATE public.product_stock ps
       SET quantity = ps.quantity - _it.delivered_qty,
           updated_at = now()
     WHERE ps.product_id = _it.product_id
       AND COALESCE(ps.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
           = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND ps.warehouse_id = NEW.warehouse_id
       AND ps.quantity >= _it.delivered_qty;

    -- ٥) شبكة أمان للتزامن: طلبين متزامنين ممكن يعدّوا الفحص اللي فوق. الـUPDATE
    -- نفسه بياخد قفل الصف وبيعيد تقييم شرط الكفاية بعد فك القفل.
    IF NOT FOUND THEN
      SELECT COALESCE(quantity, 0) INTO _current
      FROM public.product_stock
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
            = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = NEW.warehouse_id;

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
