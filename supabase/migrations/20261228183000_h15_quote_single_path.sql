-- ============================================================================
-- 20261228183000_h15_quote_single_path.sql — H15-v1
-- البنود: 2.12 (مسار العرض الواحد — الرأس يتبع البنود) · 6.4 (تكرار وظيفي)
--
-- ما وجدناه: enforce_quote_totals_consistency() تفحص **الحساب الداخلي فقط**
--   (total = subtotal − discount + tax) ولا تقارن أبدًا بمجموع بنود العرض.
--   عشان كده عرض بـ total 5130 ومجموع بنود 4500 مرّ بلا اعتراض.
--
-- الحل: فحص مؤجل عند الـCOMMIT يقارن الرأس بمجموع البنود فعليًا،
--   + التحويل لأمر بيع يعيد حساب المجاميع من البنود لا من رأس قديم.
-- ============================================================================
\set ON_ERROR_STOP on

DO $$ BEGIN RAISE NOTICE 'H15-v1 execute | db=% | user=%', current_database(), current_user; END $$;

-- ---------------------------------------------------------------------------
-- 1) الرأس = البنود (مؤجل: البنود بتتكتب بعد الرأس في save_quotation_with_items)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.nz_quote_totals_from_lines()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
AS $$
DECLARE
  _q uuid;
  _head record; _lines numeric; _n int;
BEGIN
  IF TG_TABLE_NAME = 'quotes' THEN
    _q := COALESCE(NEW.id, OLD.id);
  ELSE
    _q := COALESCE(NEW.quote_id, OLD.quote_id);
  END IF;

  SELECT q.id, q.quote_number, q.subtotal, q.discount_amount, q.tax_amount, q.total_amount, q.status
    INTO _head FROM public.quotes q WHERE q.id = _q;
  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT count(*), COALESCE(SUM(i.total_price),0) INTO _n, _lines
    FROM public.quote_items i WHERE i.quote_id = _q;

  IF _n = 0 THEN RETURN NULL; END IF;   -- عرض بلا بنود: مش شغلنا هنا

  IF ABS(COALESCE(_head.subtotal,0) - _lines) > 0.01 THEN
    RAISE EXCEPTION 'QUOTE_TOTALS_FROM_LINES: العرض % — إجمالي رأس العرض % لا يساوي مجموع بنوده %. الفرق %. صحّح إجمالي البنود أو أعد حفظ العرض من الشاشة.',
      COALESCE(_head.quote_number, _q::text), COALESCE(_head.subtotal,0), _lines,
      (COALESCE(_head.subtotal,0) - _lines)
      USING ERRCODE = 'NZ005',
      HINT = 'رأس العرض لازم يساوي مجموع إجماليات بنوده. لو العرض فيه خصم، الخصم على الرأس مش على البند.';
  END IF;

  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_nz_quote_lines_totals ON public.quote_items;
CREATE CONSTRAINT TRIGGER trg_nz_quote_lines_totals
  AFTER INSERT OR UPDATE OR DELETE ON public.quote_items
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.nz_quote_totals_from_lines();

DROP TRIGGER IF EXISTS trg_nz_quote_header_totals ON public.quotes;
CREATE CONSTRAINT TRIGGER trg_nz_quote_header_totals
  AFTER UPDATE OF subtotal, discount_amount, tax_amount, total_amount ON public.quotes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.nz_quote_totals_from_lines();

-- ---------------------------------------------------------------------------
-- 2) التحويل لأمر بيع: المجاميع من البنود، لا من رأس قديم
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.convert_quote_to_order(p_quote_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant UUID;
  v_quote RECORD;
  v_order_id UUID;
  v_order_no TEXT;
  v_item_count INT;
  v_rounding_count INT;
  v_warn_notes TEXT;
  v_lines_total NUMERIC;
  v_total NUMERIC;
BEGIN
  PERFORM set_config('app.writer', 'convert_quote_to_order', true);
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT * INTO v_quote FROM public.quotes WHERE id = p_quote_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quote not found'; END IF;
  IF v_quote.status = 'converted' THEN RAISE EXCEPTION 'Quote already converted'; END IF;
  IF v_quote.status NOT IN ('accepted','sent') THEN
    RAISE EXCEPTION 'Only accepted/sent quotes can be converted (current: %)', v_quote.status;
  END IF;
  IF v_quote.valid_until < CURRENT_DATE THEN RAISE EXCEPTION 'Quote expired on %', v_quote.valid_until; END IF;

  SELECT COUNT(*), COALESCE(SUM(total_price),0) INTO v_item_count, v_lines_total
    FROM public.quote_items WHERE quote_id = p_quote_id;
  IF v_item_count = 0 THEN RAISE EXCEPTION 'Cannot convert a quote with no items'; END IF;

  -- H15/2.12: المجاميع من البنود. رأس العرض قد يكون مخالفًا لبنوده (فرق 630 مرصود).
  v_total := v_lines_total - COALESCE(v_quote.discount_amount,0) + COALESCE(v_quote.tax_amount,0);
  IF v_total <= 0 THEN
    RAISE EXCEPTION 'QUOTE_TOTAL_NON_POSITIVE: مجموع البنود بعد الخصم والضريبة = % — مش ممكن تحويله', v_total;
  END IF;

  SELECT COUNT(*) INTO v_rounding_count
  FROM public.quote_items
  WHERE quote_id = p_quote_id AND quantity != FLOOR(quantity);

  v_warn_notes := COALESCE(v_quote.notes, '');
  IF v_rounding_count > 0 THEN
    v_warn_notes := v_warn_notes ||
      E'\n[تنبيه نظام] تم تقريب ' || v_rounding_count || ' بند(بنود) ذات كميات كسرية إلى أعداد صحيحة.';
  END IF;

  v_order_no := 'SO-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6);

  INSERT INTO public.sales_orders (tenant_id, order_number, customer_id, status, subtotal,
                                    discount_amount, tax_amount, total_amount, notes, created_by)
  VALUES (v_tenant, v_order_no, v_quote.customer_id, 'pending', v_lines_total,
          v_quote.discount_amount, v_quote.tax_amount, v_total, v_warn_notes, auth.uid())
  RETURNING id INTO v_order_id;

  INSERT INTO public.sales_order_items (tenant_id, order_id, product_id, variant_id, quantity,
                                         unit_price, discount_percentage, total_price, notes)
  SELECT v_tenant, v_order_id, product_id, variant_id,
         GREATEST(1, ROUND(quantity)::INT),
         unit_price, discount_percentage, total_price, notes
  FROM public.quote_items WHERE quote_id = p_quote_id;

  UPDATE public.quotes SET status = 'converted', converted_order_id = v_order_id WHERE id = p_quote_id;
  RETURN v_order_id;
END $function$;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM pg_trigger WHERE tgname IN ('trg_nz_quote_lines_totals','trg_nz_quote_header_totals') AND NOT tgisinternal;
  RAISE NOTICE 'H15-v1 VERIFY | quote_triggers=%', n;
END $$;

