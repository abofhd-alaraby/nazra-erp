-- TENANT-ISO — إصلاح دفاعي لفجوة عزل بين شركات اتلقطت في مراجعة داخلية.
-- تفاصيل إعادة الإنتاج مش منشورة.
--
-- الفحص في تلات دوال، والبوابة `set_dn_item_tenant`.
--
-- **النتيجة المقاسة:** المحاولة بترجع رفض `TENANT_MISMATCH_PRODUCT` على الجسم
-- المدموج **و** على جسم DOC-01 — الإصلاح مش معتمد على جسم دالة معيّن، لأن
-- البوابة في `set_dn_item_tenant` مش في جسم الترحيل.
--
-- **السبب البنيوي:** مفيش أي قيد بيربط مستأجر صف الرصيد بمستأجر الصنف أو المخزن.
-- قيود `product_stock` الموجودة: PK · UNIQUE(product,variant,warehouse) ·
-- 3 مفاتيح أجنبية مستقلة. و`set_dn_item_tenant` بينسخ مستأجر المستند على
-- البند وبس، من غير ما يتحقق من مستأجر الصنف.
--
-- **ليه فحص مش قيد مركّب:** القيد محتاج الميجريشن تتنفذ على بيانات موجودة، وأي
-- صف منحرف هيمنعها. الفحص بيقفل نفس الطريق من غير ما نلمس صف واحد.
--
-- تلات نقاط، وكل واحدة ليها سبب:
--   ١) set_dn_item_tenant       — البوابة: البند ما ياخدش مستأجر المستند وصنفه
--                                 من شركة تانية.
--   ٢) apply_dn_stock_on_post   — المخزن والأصناف بتوع نفس شركة المستند (دفاع
--                                 في العمق لو حد كتب بندًا بمسار تاني).
--   ٣) nz_invoice_move_stock    — نفس الحاجة على مسار الفاتورة.
--
-- الأثر على البيانات الموجودة: صفر. الدوال بترفض كتابة جديدة، ما بتصلحش صفوف.
--
-- الترتيب: بعد 20270101050000 — بيعيد تعريف apply_dn_stock_on_post بنفس جسمه
-- المدموج + الفحص، فلازم يكون آخر واحد بيلمس الدالة دي.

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

  -- عزل المستأجر: البند ما ياخدش مستأجر المستند وصنفه تابع لشركة تانية.
  PERFORM 1 FROM public.products p
   WHERE p.id = NEW.product_id AND p.tenant_id = NEW.tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'TENANT_MISMATCH_PRODUCT: الصنف % مش تابع للشركة % — البند ما يتقبلش',
      NEW.product_id, NEW.tenant_id USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END $function$;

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

  -- عزل المستأجر: المستند ما يخصمش من مخزن ولا صنف مش بتاع شركته.
  perform 1 from public.warehouses w
   where w.id = new.warehouse_id and w.tenant_id = new.tenant_id;
  if not found then
    raise exception 'TENANT_MISMATCH_WAREHOUSE: مخزن الإذن % مش تابع للشركة %',
      new.warehouse_id, new.tenant_id using errcode = '42501';
  end if;

  if exists (select 1 from public.delivery_note_items dni
               join public.products p on p.id = dni.product_id
              where dni.delivery_id = new.id
                and p.tenant_id is distinct from new.tenant_id) then
    raise exception 'TENANT_MISMATCH_PRODUCT: المستند % فيه صنف تابع لشركة تانية',
      coalesce(new.delivery_number, new.id::text) using errcode = '42501';
  end if;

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

  -- عزل المستأجر: الفاتورة ما تحرّكش مخزون مش بتاع شركتها.
  perform 1 from public.warehouses w where w.id = _wh and w.tenant_id = v_inv.tenant_id;
  if not found then
    raise exception 'TENANT_MISMATCH_WAREHOUSE: مخزن الفاتورة % مش تابع للشركة %', _wh, v_inv.tenant_id
      using errcode = '42501';
  end if;

  if exists (select 1 from public.invoice_items ii
               join public.products p on p.id = ii.product_id
              where ii.invoice_id = _invoice_id
                and p.tenant_id is distinct from v_inv.tenant_id) then
    raise exception 'TENANT_MISMATCH_PRODUCT: الفاتورة % فيها صنف تابع لشركة تانية',
      coalesce(v_inv.invoice_number, _invoice_id::text) using errcode = '42501';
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
