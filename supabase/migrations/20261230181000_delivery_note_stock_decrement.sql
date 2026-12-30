-- =====================================================================
-- إذن التسليم: صرف المخزون كان بيترفض دايمًا.
--
-- المقيس (2026-12-30، بناء `main` + حزمة خريطة الترحيل + إصلاح حالة سجل الترحيل):
--   · الرصيد قبل النداء: product_stock = ١٠ للصنف في المخزن (من إيصال استلام مرحّل).
--   · post_delivery_note لـ٥ وحدات ⇒
--     STOCK_NEGATIVE: الصنف «…» في مخزن «…» — المطلوب صرف 5 والمتاح 0 والعجز 5
--   · السبب: apply_dn_stock_on_post بتعمل INSERT ... ON CONFLICT DO UPDATE بالكمية السالبة.
--     تريجر private.nz_stock_guard بيشتغل BEFORE INSERT قبل ما PostgreSQL يحسم التعارض،
--     فبيشوف OLD = NULL ⇒ «المتاح ٠» ويرمي الاستثناء. يعني كل إذن تسليم بيفشل،
--     وساق التكلفة (COGS / المخزون) مش بتترحّل خالص.
--
-- الإصلاح: خصم بـUPDATE الأول، وINSERT فقط لو مفيش صف. الحارس بيفضل زي ما هو
-- وبيقيس الرصيد الحقيقي، والحالة اللي بيمنعها فعلًا (صرف بلا رصيد) لسه ممنوعة.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- =====================================================================

create or replace function public.apply_dn_stock_on_post()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
DECLARE
  _it record;
  _current numeric;
  _uid uuid;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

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

    -- Decrement the balance in place first: an INSERT ... ON CONFLICT would reach
    -- nz_stock_guard as an INSERT with OLD = NULL, which reads as "nothing in stock".
    UPDATE public.product_stock
       SET quantity = quantity - _it.delivered_qty, updated_at = now()
     WHERE product_id = _it.product_id
       AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND warehouse_id = NEW.warehouse_id;

    IF NOT FOUND THEN
      INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
      VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, -_it.delivered_qty, now());
    END IF;
  END LOOP;

  RETURN NEW;
END $function$;

-- بوابة: المسار مابيرجعش لصيغة INSERT ... ON CONFLICT بالكمية السالبة.
do $$
declare
  _src text;
begin
  select p.prosrc into _src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'apply_dn_stock_on_post';
  if _src is null then
    raise exception 'GATE FAILED: apply_dn_stock_on_post مش موجودة';
  end if;
  if position('IF NOT FOUND' in _src) = 0 or _src !~ 'UPDATE public\.product_stock' then
    raise exception 'GATE FAILED: صرف إذن التسليم رجع لصيغة INSERT ... ON CONFLICT — الحارس هيرفض كل صرف';
  end if;
end $$;
