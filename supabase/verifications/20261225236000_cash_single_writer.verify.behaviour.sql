-- 20261225236000_cash_single_writer.verify.behaviour.sql
--
-- اختبار سلوكي **معزول**: كل الفحوص جوه ترانساكشن واحدة بتتقفل بـROLLBACK.
-- مفيش أي أثر باقٍ على القاعدة: مفيش صف بيتحفظ، ولا رقم حركة، ولا رصيد بيتغيّر.
-- النتائج بتطلع كـNOTICE (مش صفوف في جدول) عشان ما تحتاجش كتابة أصلًا.
--
-- التشغيل:  psql -f هذا الملف
-- المتوقع:  كل سطر يبدأ بـBEHAVIOUR|PASS — و0 صفوف متأثرة بعد الـROLLBACK.

\pset pager off
\set QUIET on

BEGIN;

SELECT set_config('request.jwt.claim.sub','11111111-2222-3333-4444-555555555555',true) IS NOT NULL AS ctx;
-- نلعب دور العميل الحقيقي: من غير كده السوبر يوزر بيتخطى RLS والفحص بيرجع PASS كاذب
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_id uuid; v_msg text;
  v_before int; v_after int;
  v_bal0 numeric; v_bal1 numeric;
  v_pay int;
  v_non_before int; v_non_after int;
  reg uuid := '60000000-0000-0000-0000-000000000001';
  reg_other uuid := '60000000-0000-0000-0000-000000000002';
  cust uuid := 'c0000000-0000-0000-0000-00000000000a';
BEGIN
  SELECT count(*) INTO v_before FROM public.cash_transactions WHERE register_id = reg;
  SELECT current_balance INTO v_bal0 FROM public.cash_registers WHERE id = reg;

  -- ١) فاتورة كاش: لازم تتحفظ بلا فشل
  BEGIN
    v_id := public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','cash', 'status','draft',
      'subtotal',500, 'total_amount',500, 'cash_register_id', reg), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|PASS|cash invoice saved without error|%', v_id;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|cash invoice save|% %', SQLSTATE, v_msg;
  END;

  SELECT count(*) INTO v_after FROM public.cash_transactions WHERE register_id = reg;
  SELECT current_balance INTO v_bal1 FROM public.cash_registers WHERE id = reg;

  IF (v_after - v_before) = 1 THEN
    RAISE NOTICE 'BEHAVIOUR|PASS|exactly one cash movement|delta=%', (v_after - v_before);
  ELSE
    RAISE NOTICE 'BEHAVIOUR|FAIL|cash movement count|delta=%', (v_after - v_before);
  END IF;

  IF (v_bal1 - v_bal0) = 500 THEN
    RAISE NOTICE 'BEHAVIOUR|PASS|register balance +500 once|delta=%', (v_bal1 - v_bal0);
  ELSE
    RAISE NOTICE 'BEHAVIOUR|FAIL|register balance|delta=%', (v_bal1 - v_bal0);
  END IF;

  -- ٢) فاتورة غير كاش مع تمرير خزنة: مفيش حركة كاش
  SELECT count(*) INTO v_non_before FROM public.cash_transactions WHERE register_id = reg;
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','bank_transfer', 'status','draft',
      'subtotal',300, 'total_amount',300, 'cash_register_id', reg), '[]'::jsonb);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|non-cash save|% %', SQLSTATE, v_msg;
  END;
  SELECT count(*) INTO v_non_after FROM public.cash_transactions WHERE register_id = reg;
  IF (v_non_after - v_non_before) = 0 THEN
    RAISE NOTICE 'BEHAVIOUR|PASS|non-cash with register creates no cash movement|delta=0';
  ELSE
    RAISE NOTICE 'BEHAVIOUR|FAIL|non-cash with register|delta=%', (v_non_after - v_non_before);
  END IF;

  -- ٣) خزنة شركة تانية: لازم تترفض
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','cash', 'status','draft',
      'subtotal',100, 'total_amount',100, 'cash_register_id', reg_other), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|FAIL|other-tenant register was accepted|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|other-tenant register rejected|% %', SQLSTATE, v_msg;
  END;

  -- ٤) إدخال مباشر على cash_transactions من العميل: لازم يترفض بالـRLS
  BEGIN
    INSERT INTO public.cash_transactions (register_id, transaction_type, amount, tenant_id)
    VALUES (reg, 'income', 1, 'a0000000-0000-0000-0000-000000000001');
    RAISE NOTICE 'BEHAVIOUR|FAIL|direct cash_transactions insert was accepted|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|direct cash_transactions insert rejected|%', left(v_msg, 80);
  END;
END $$;

ROLLBACK;

\set QUIET off
SELECT 'POST_ROLLBACK|'||count(*)||' صفوف كاش على صندوق الاختبار (ما اتغيّرتش)' AS after_rollback
  FROM public.cash_transactions WHERE register_id = '60000000-0000-0000-0000-000000000001';
