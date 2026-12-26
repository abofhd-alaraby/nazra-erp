-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: بلا أثر على بناء نظيف
-- no effect - the function is already there
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
CREATE OR REPLACE FUNCTION public.record_supplier_payment(
  _supplier_id uuid,
  _amount numeric,
  _payment_method text,
  _payment_date date,
  _reference_number text DEFAULT NULL,
  _notes text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  _id uuid;
  _tenant uuid;
BEGIN
  _tenant := public.get_current_tenant();
  IF _tenant IS NULL THEN
    RAISE EXCEPTION 'no tenant for current user';
  END IF;
  IF _amount IS NULL OR _amount <= 0 THEN
    RAISE EXCEPTION 'invalid amount';
  END IF;

  INSERT INTO public.supplier_payments (
    tenant_id, supplier_id, amount, payment_method, payment_date,
    reference_number, notes, created_by
  ) VALUES (
    _tenant, _supplier_id, _amount, _payment_method::public.payment_method, _payment_date,
    _reference_number, _notes, auth.uid()
  ) RETURNING id INTO _id;

  UPDATE public.suppliers
     SET current_balance = COALESCE(current_balance, 0) - _amount,
         last_transaction_date = _payment_date,
         updated_at = now()
   WHERE id = _supplier_id;

  RETURN _id;
END
$fn$;

GRANT EXECUTE ON FUNCTION public.record_supplier_payment(uuid, numeric, text, date, text, text) TO authenticated;
