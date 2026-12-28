-- ============================================================================
-- 20261228181000_33_stock_guard.sql — 3.3 المخزون السالب + ثبات الرصيد مع الحركات
--
-- ملاحظة تحميل أولي (مهمة): أي تحميل بيانات أولي أو استيراد أرصدة افتتاحية لازم يكتب
-- حركة مخزون مع كل رصيد. بعد هذه الحزمة، رصيد بلا حركة يُرفض عند الـCOMMIT.
--
-- البنود: 3.3 (سالب) · 3.1 (الرصيد مش من الحركات)
-- المرحلة: كل الفحوص فعّالة فورًا (لا مرحلة observe) لأنها تمنع فساد بيانات لا تغيير واجهة.
-- ============================================================================
\set ON_ERROR_STOP on
BEGIN;

DO $$ BEGIN
  RAISE NOTICE '3.3 execute | db=% | user=%', current_database(), current_user;
END $$;

-- ---------------------------------------------------------------------------
-- 1) حارس فوري: لا رصيد سالب، ولا حذف صف رصيد له حركات أو رصيد غير صفر.
--    (الفحص الفوري ضروري للرسالة الواضحة؛ ثبات الحركات مؤجل للـCOMMIT — البند 3)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.nz_stock_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
AS $$
DECLARE
  _sku text; _wh text; _want numeric; _zero uuid := '00000000-0000-0000-0000-000000000000';
  _n int;
BEGIN
  IF TG_OP = 'DELETE' THEN
    SELECT count(*) INTO _n FROM public.stock_movements m
     WHERE m.product_id = OLD.product_id
       AND COALESCE(m.variant_id,_zero) = COALESCE(OLD.variant_id,_zero)
       AND (m.to_warehouse_id = OLD.warehouse_id OR m.from_warehouse_id = OLD.warehouse_id);
    IF _n > 0 OR COALESCE(OLD.quantity,0) <> 0 THEN
      SELECT p.name INTO _sku FROM public.products p WHERE p.id = OLD.product_id;
      RAISE EXCEPTION 'STOCK_ROW_DELETE_BLOCKED: لا يُحذف صف رصيد للصنف «%» — له % حركة ورصيده %',
        COALESCE(_sku, OLD.product_id::text), _n, COALESCE(OLD.quantity,0)
        USING ERRCODE = 'NZ004';
    END IF;
    RETURN OLD;
  END IF;

  IF COALESCE(NEW.quantity,0) < 0 THEN
    SELECT p.name INTO _sku FROM public.products p WHERE p.id = NEW.product_id;
    SELECT w.name INTO _wh  FROM public.warehouses w WHERE w.id = NEW.warehouse_id;
    _want := COALESCE(OLD.quantity,0) - COALESCE(NEW.quantity,0);
    RAISE EXCEPTION 'STOCK_NEGATIVE: الصنف «%» في مخزن «%» — المطلوب صرف % والمتاح % والعجز %',
      COALESCE(_sku, NEW.product_id::text), COALESCE(_wh, NEW.warehouse_id::text),
      _want, COALESCE(OLD.quantity,0), (_want - COALESCE(OLD.quantity,0))
      USING ERRCODE = 'NZ003';
  END IF;

  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_nz_stock_guard ON public.product_stock;
CREATE TRIGGER trg_nz_stock_guard
  BEFORE INSERT OR UPDATE OF quantity OR DELETE ON public.product_stock
  FOR EACH ROW EXECUTE FUNCTION private.nz_stock_guard();

-- ---------------------------------------------------------------------------
-- 2) ثبات مؤجل: عند الـCOMMIT، كل رصيد لازم يساوي (وارد − صادر) لنفس (الصنف، المتغير، المخزن).
--    مؤجل عشان ترتيب الكتابة داخل الدالة ما يهمّش — المهم الحالة النهائية.
--    (ثلاث دوال موجودة بتحدّث الرصيد قبل ما تكتب الحركة: cancel_credit_note ·
--     reverse_stock_for_credit_note · وبعض المسارات في apply_dn — الفحص المؤجل بيغطيها كلها.)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.nz_stock_assert_balance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
AS $$
DECLARE
  _zero uuid := '00000000-0000-0000-0000-000000000000';
  _moved numeric; _sku text;
  _qty numeric; _wh uuid; _prod uuid; _var uuid;
BEGIN
  -- الحالة النهائية تُقرأ من الجدول لا من NEW: NEW متجمّدة وقت الحدث، وأي معاملة
  -- بتحدّث نفس صف الرصيد أكتر من مرة (سطرين لنفس الصنف في نفس المستند) كانت هتترفض غلط.
  SELECT ps.quantity, ps.warehouse_id, ps.product_id, ps.variant_id
    INTO _qty, _wh, _prod, _var
    FROM public.product_stock ps WHERE ps.id = NEW.id;
  IF NOT FOUND THEN
    RETURN NULL;   -- الصف اتحذف في نفس المعاملة: الحذف محروس في التريجر الفوري
  END IF;

  SELECT COALESCE(SUM(CASE WHEN m.to_warehouse_id   = _wh THEN  m.quantity ELSE 0 END),0)
       - COALESCE(SUM(CASE WHEN m.from_warehouse_id = _wh THEN  m.quantity ELSE 0 END),0)
    INTO _moved
    FROM public.stock_movements m
   WHERE m.product_id = _prod
     AND COALESCE(m.variant_id,_zero) = COALESCE(_var,_zero)
     AND (m.to_warehouse_id = _wh OR m.from_warehouse_id = _wh);

  IF COALESCE(_qty,0) <> _moved THEN
    SELECT p.name INTO _sku FROM public.products p WHERE p.id = _prod;
    RAISE EXCEPTION 'STOCK_WITHOUT_MOVEMENT: رصيد الصنف «%» في المخزن % لازم يساوي حركاته — الرصيد % ومجموع الحركات %',
      COALESCE(_sku, _prod::text), _wh::text, COALESCE(_qty,0), _moved
      USING ERRCODE = 'NZ002';
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_nz_stock_balance ON public.product_stock;
CREATE CONSTRAINT TRIGGER trg_nz_stock_balance
  AFTER INSERT OR UPDATE OF quantity ON public.product_stock
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.nz_stock_assert_balance();

-- ---------------------------------------------------------------------------
-- 3) مسار التسوية الموثّق: سبب إلزامي + صلاحية + حركة adjustment مع الرصيد
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.nz_stock_adjust(
  p_product_id uuid, p_warehouse_id uuid, p_delta numeric, p_reason text,
  p_variant_id uuid DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _tenant uuid; _mv uuid;
BEGIN
  -- الصلاحية أولًا: الرفض لازم يسبق أي قراءة أو كتابة.
  IF auth.uid() IS NOT NULL
     AND NOT (public.has_role(auth.uid(), 'admin'::public.app_role)
              OR public.has_role(auth.uid(), 'accountant'::public.app_role)) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسوية المخزون مقصورة على مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;

  IF p_reason IS NULL OR length(btrim(p_reason)) < 5 THEN
    RAISE EXCEPTION 'ADJUST_REASON_REQUIRED: التسوية تحتاج سببًا مكتوبًا (5 أحرف على الأقل)'
      USING ERRCODE = 'check_violation';
  END IF;
  _tenant := public.get_current_tenant();
  IF _tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا شركة' USING ERRCODE = 'check_violation';
  END IF;
  PERFORM set_config('app.writer','nz_stock_adjust',true);

  INSERT INTO public.stock_movements
    (tenant_id, product_id, variant_id,
     from_warehouse_id, to_warehouse_id, movement_type, quantity, reference_type, notes, created_by)
  VALUES
    (_tenant, p_product_id, p_variant_id,
     CASE WHEN p_delta < 0 THEN p_warehouse_id END,
     CASE WHEN p_delta > 0 THEN p_warehouse_id END,
     'adjustment', abs(p_delta), 'adjustment', 'تسوية: ' || p_reason, auth.uid())
  RETURNING id INTO _mv;

  INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
  VALUES (_tenant, p_product_id, p_variant_id, p_warehouse_id, p_delta, now())
  ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
  DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

  RETURN _mv;
END $$;

-- ---------------------------------------------------------------------------
-- 4) فهرس لقراءة الحركات بالاتجاهين (الفحص المؤجل بيلف على كل صف تغيّر)
-- ---------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_stock_movements_prod_var_from ON public.stock_movements (product_id, variant_id, from_warehouse_id);
CREATE INDEX IF NOT EXISTS idx_stock_movements_prod_var_to   ON public.stock_movements (product_id, variant_id, to_warehouse_id);

DO $$
DECLARE n_trg int; n_fn int;
BEGIN
  SELECT count(*) INTO n_trg FROM pg_trigger WHERE tgname IN ('trg_nz_stock_guard','trg_nz_stock_balance') AND NOT tgisinternal;
  SELECT count(*) INTO n_fn FROM pg_proc p JOIN pg_namespace ns ON ns.oid=p.pronamespace
   WHERE (ns.nspname='private' AND p.proname IN ('nz_stock_guard','nz_stock_assert_balance'))
      OR (ns.nspname='public' AND p.proname='nz_stock_adjust');
  RAISE NOTICE '3.3 VERIFY | triggers=% funcs=%', n_trg, n_fn;
END $$;

COMMIT;
