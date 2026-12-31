-- رجوع 20270101060000_tenant_isolation_stock_path
--
-- اللي بيعمله الترحيل: بيضيف فحص مستأجر في تلات دوال — set_dn_item_tenant ·
-- apply_dn_stock_on_post · nz_invoice_move_stock.
--
-- الرجوع بيرجّع التلاتة **لتعريفاتهم اللي كانت سارية قبل الترحيل**:
--   set_dn_item_tenant        — النسخة اللي من غير فحص (من غير مستأجر الصنف)
--   apply_dn_stock_on_post    — الجسم المدموج من 20270101050000
--   nz_invoice_move_stock     — تعريف DOC-01 من 20270101030000
--
-- **تحذير مقصود:** الرجوع بيفتح فجوة العزل بين الشركات تاني. ده رجوع
-- للسلوك السابق، مش إصلاح. مايتشغّلش على قاعدة فيها أكتر من شركة حقيقية
-- من غير قرار واعي.
--
-- صفر تغيير في الجداول أو الصلاحيات أو التريجرات — الدوال بس.

-- ⚠️ نافذة مفتوحة أثناء الرجوع
--
-- الرجوع ده بيسيب مسار المخزون **بلا فحص عزل** من لحظة تطبيقه لحد ما
-- 20270101060000 يترجع. الحماية بترجع بإعادة التطبيق، مش بالرجوع: الرجوع
-- ما بيسيبش النظام في وضع مقفول، بيسيبه في الوضع اللي كان عليه قبل الإصلاح.
--
-- عشان كده النافذة دي لازم تكون قصيرة ومحدودة بحدود صيانة معلنة، ومتحسوبش
-- كأنها حالة آمنة.
--
-- **اللي مش مقيس:** اتقاس إن العزل ٣/٣ بعد الرجوع **وإعادة التطبيق**، مش
-- الحالة اللي بينهم. مفيش قياس على النافذة نفسها.

begin;

create or replace function public.set_dn_item_tenant()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
BEGIN
  IF NEW.tenant_id IS NULL THEN
    SELECT tenant_id INTO NEW.tenant_id FROM public.delivery_notes WHERE id = NEW.delivery_id;
  END IF;
  IF NEW.tenant_id IS NULL THEN RAISE EXCEPTION 'tenant_id required for delivery_note_items'; END IF;
  RETURN NEW;
END $function$;;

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

create or replace function public.nz_invoice_move_stock(_invoice_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_inv   record;
  _it     record;
  _wh     uuid;
  _moved  int := 0;
  _uid    uuid := auth.uid();
begin
  select i.id, i.tenant_id, i.invoice_number, i.created_by, i.warehouse_id into v_inv
    from public.invoices i where i.id = _invoice_id;
  if v_inv.id is null then
    return jsonb_build_object('moved', 0, 'reason', 'invoice_not_found');
  end if;

  -- مفيش حركة تانية لنفس الفاتورة
  if exists (select 1 from public.stock_movements s
              where s.reference_type = 'invoice' and s.reference_id = _invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'already_moved');
  end if;

  -- مفيش إذن تسليم: الفاتورة هي المالك
  if not public.nz_invoice_owns_stock(_invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'delivery_note_owns');
  end if;

  -- مخزن الفاتورة المحدد — ممنوع تغييره بصمت.
  --
  -- تصحيح ٢٠٢٦-١٢-٣١: الكود كان بياخد أول مخزن نشط بالتاريخ، وده ممكن يخالف مخزن
  -- الفاتورة نفسها فيخصم من مخزن تاني. دلوقتي: المخزن اللي على الفاتورة، ولو ناقص
  -- بنرفض برسالة واضحة بدل ما نختار واحد تاني من عندنا.
  _wh := v_inv.warehouse_id;
  if _wh is null then
    raise exception 'DOC01_NO_INVOICE_WAREHOUSE: الفاتورة % مالها مخزن محدد — الحركة محتاجة مخزن صريح على الفاتورة.',
      coalesce(v_inv.invoice_number, _invoice_id::text)
      using errcode = 'check_violation';
  end if;

  for _it in
    select ii.product_id, ii.variant_id, ii.quantity
      from public.invoice_items ii
     where ii.invoice_id = _invoice_id and ii.product_id is not null
  loop
    -- الصف لازم يكون موجود قبل الخصم — الحارس بيرفض السالب على UPDATE
    insert into public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    values (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 0, now())
    on conflict (product_id, coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    do nothing;

    update public.product_stock
       set quantity = quantity - _it.quantity,
           updated_at = now()
     where product_id = _it.product_id
       and coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = coalesce(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
       and warehouse_id = _wh;

    insert into public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity,
       reference_type, reference_id, notes, created_by)
    values
      (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 'out', _it.quantity,
       'invoice', _invoice_id, 'INV ' || coalesce(v_inv.invoice_number, _invoice_id::text), _uid);

    _moved := _moved + 1;
  end loop;

  return jsonb_build_object('moved', _moved, 'warehouse_id', _wh);
end;
$function$;

commit;
