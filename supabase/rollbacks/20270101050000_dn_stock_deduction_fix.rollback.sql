-- رجوع 20270101050000_dn_stock_deduction_fix
--
-- اللي بيعمله الترحيل: بيستبدل apply_dn_stock_on_post بجسم مدموج — جسم #94
-- (تخطّي DOC-01، تحذير sync_logs، إدخال صفر ثم UPDATE) + فحص كفاية #83
-- (استثناء NT001 بإجمالي المستند، فحص كفاية قبل أي خصم، شبكة أمان IF NOT FOUND).
--
-- الرجوع بيرجّع الدالة **لتعريفها اللي كان ساريًا قبل الترحيل**، وهو التعريف
-- اللي حطّته 20270101030000_doc01_full. مش رجوع لتعريف المنشورة، ولا لتعريف
-- قبل DOC-01 — الترحيل بياخد محل DOC-01، فالرجوع بيرجّع لحالة DOC-01.
--
-- التريجرات نفسها ما بتتغيّرش: الترحيل بيستبدل جسم الدالة بس، والرجوع كذلك.
-- صفر تغيير في الجداول أو الصلاحيات.
--
-- التحقق: بعد الرجوع لازم يكون md5(pg_get_functiondef) للدالة مساويًا للقيمة
-- المسجّلة في supabase/verification/02-inv-wh/rollback_expected_md5.txt.

begin;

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

  -- DOC-01: لو الفاتورة المرتبطة حرّكت المخزون قبل كده، الإذن مايحركش تاني — منع الصرف المزدوج.
  IF NEW.invoice_id IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.stock_movements s
        WHERE s.reference_type = 'invoice' AND s.reference_id = NEW.invoice_id) THEN
    RAISE WARNING 'DOC-01: الإذن % اتخطى حركة المخزون — الفاتورة % حرّكتها بالفعل',
      NEW.delivery_number, NEW.invoice_id;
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

    -- Decrement product_stock.
    -- تصحيح ٢٠٢٦-١٢-٣١: الإدخال بالسالب كان بيرمي STOCK_NEGATIVE من nz_stock_guard
    -- قبل ما ON CONFLICT DO UPDATE يشتغل، فـ post_delivery_note كانت بتفشل على أي صنف
    -- ليه صف موجود. الصف بيتعمل بصفر لو مش موجود، وبعدها UPDATE هو اللي بيخصم.
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 0, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO NOTHING;

    UPDATE public.product_stock
       SET quantity = quantity - _it.delivered_qty, updated_at = now()
     WHERE product_id = _it.product_id
       AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND warehouse_id = NEW.warehouse_id;
  END LOOP;

  RETURN NEW;
END $function$;

-- تأكيد إن الرجوع رجّع التعريف المتوقع
do $$
declare
  _md5 text;
begin
  select md5(pg_get_functiondef(p.oid)) into _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'apply_dn_stock_on_post';
  raise notice 'rollback 20270101050000: apply_dn_stock_on_post md5 = %', _md5;
end $$;

commit;
