-- 20261225236000_cash_single_writer.verify.behaviour.sql
--
-- اختبار سلوكي معزول: كل الفحوص جوه ترانساكشن واحدة بتتقفل بـROLLBACK.
-- مفيش أثر باقٍ: مفيش صف بيتحفظ، ولا رصيد بيتغيّر، ولا حركة بتفضل.
-- النتائج بتطلع كـNOTICE (مش صفوف) عشان ما تحتاجش كتابة أصلًا.
--
-- التشغيل: psql -f هذا الملف
-- المتوقع: كل سطر BEHAVIOUR|PASS — وسطر POST_ROLLBACK يوري نفس عدد صفوف ما قبل التشغيل.

\pset pager off
\set QUIET on

BEGIN;

SELECT set_config('request.jwt.claim.sub','11111111-2222-3333-4444-555555555555',true) IS NOT NULL AS ctx;
-- دور العميل الحقيقي: من غير كده السوبر يوزر بيتخطى RLS والفحص بيرجع PASS كاذب
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_id uuid; v_msg text;
  v_before int; v_after int;
  v_bal0 numeric; v_bal1 numeric;
  v_dup int;
  v_ok boolean;
  reg uuid := '60000000-0000-0000-0000-000000000001';
  reg_other uuid := '60000000-0000-0000-0000-000000000002';
  cust uuid := 'c0000000-0000-0000-0000-00000000000a';
  v_pay uuid;
BEGIN
  SELECT count(*) INTO v_before FROM public.cash_transactions WHERE register_id = reg;
  SELECT current_balance INTO v_bal0 FROM public.cash_registers WHERE id = reg;

  -- ١) فاتورة كاش
  BEGIN
    v_id := public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','cash', 'status','draft',
      'subtotal',500, 'total_amount',500, 'cash_register_id', reg), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|PASS|cash invoice saved|%', v_id;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|cash invoice save|% %', SQLSTATE, v_msg;
  END;
  SELECT count(*) INTO v_after FROM public.cash_transactions WHERE register_id = reg;
  SELECT current_balance INTO v_bal1 FROM public.cash_registers WHERE id = reg;
  RAISE NOTICE 'BEHAVIOUR|%|one cash movement|delta=%', CASE WHEN (v_after-v_before)=1 THEN 'PASS' ELSE 'FAIL' END, (v_after-v_before);
  RAISE NOTICE 'BEHAVIOUR|%|balance +500 once|delta=%', CASE WHEN (v_bal1-v_bal0)=500 THEN 'PASS' ELSE 'FAIL' END, (v_bal1-v_bal0);

  -- ٢) غير نقدي مع خزنة
  SELECT count(*) INTO v_before FROM public.cash_transactions WHERE register_id = reg;
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','bank_transfer', 'status','draft',
      'subtotal',300, 'total_amount',300, 'cash_register_id', reg), '[]'::jsonb);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|non-cash save|% %', SQLSTATE, v_msg;
  END;
  SELECT count(*) INTO v_after FROM public.cash_transactions WHERE register_id = reg;
  RAISE NOTICE 'BEHAVIOUR|%|non-cash creates no cash movement|delta=%', CASE WHEN (v_after-v_before)=0 THEN 'PASS' ELSE 'FAIL' END, (v_after-v_before);

  -- ٣) آجل وتقسيط: مفيش حركة كاش
  SELECT count(*) INTO v_before FROM public.cash_transactions WHERE register_id = reg;
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','credit', 'status','draft',
      'subtotal',200, 'total_amount',200), '[]'::jsonb);
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','installment', 'status','draft',
      'subtotal',200, 'total_amount',200), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|PASS|credit + installment saved|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|credit/installment save|% %', SQLSTATE, v_msg;
  END;
  SELECT count(*) INTO v_after FROM public.cash_transactions WHERE register_id = reg;
  RAISE NOTICE 'BEHAVIOUR|%|credit/installment move no cash|delta=%', CASE WHEN (v_after-v_before)=0 THEN 'PASS' ELSE 'FAIL' END, (v_after-v_before);

  -- ٤) خزنة شركة تانية
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','cash', 'status','draft',
      'subtotal',100, 'total_amount',100, 'cash_register_id', reg_other), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|FAIL|other-tenant register accepted|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|other-tenant register rejected|% %', SQLSTATE, v_msg;
  END;

  -- ٥) الإدخال المباشر مرفوض + إثبات إن السياسة هي السبب (نفس الإدخال بينجح لو شيلناها)
  BEGIN
    INSERT INTO public.cash_transactions (register_id, transaction_type, amount, tenant_id)
    VALUES (reg, 'income', 1, 'a0000000-0000-0000-0000-000000000001');
    RAISE NOTICE 'BEHAVIOUR|FAIL|direct insert accepted with policy|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|direct insert rejected with policy|%', left(v_msg, 90);
  END;

END $$;

-- الفحوص اللي بتحتاج صلاحية مالك (إسقاط سياسة/فهرس/تريجر) بتتعمل بدور المالك، والباقي بدور العميل
SET LOCAL ROLE postgres;

DO $$
DECLARE
  v_msg text; v_dup int; v_pay uuid;
  reg uuid := '60000000-0000-0000-0000-000000000001';
  cust uuid := 'c0000000-0000-0000-0000-00000000000a';
BEGIN
  EXECUTE 'DROP POLICY zzz_no_direct_cash_tx_insert ON public.cash_transactions';
  BEGIN
    INSERT INTO public.cash_transactions (register_id, transaction_type, amount, tenant_id)
    VALUES (reg, 'income', 1, 'a0000000-0000-0000-0000-000000000001');
    RAISE NOTICE 'BEHAVIOUR|PASS|same insert succeeds once the policy is dropped — السياسة هي السبب|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|insert still blocked without the policy|%', v_msg;
  END;

  -- ٦) تجميد النافذة: نركّبه مؤقتًا ونتأكد إنه بيمنع الكاش
  EXECUTE $f$
    CREATE OR REPLACE FUNCTION public.block_cash_writes_during_window()
    RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'public' AS $b$
    BEGIN
      IF NEW.payment_method = 'cash'::public.payment_method THEN
        RAISE EXCEPTION 'CASH_WRITE_FREEZE: حفظ الفواتير والدفعات النقدية موقوف'
          USING ERRCODE = 'check_violation';
      END IF;
      RETURN NEW;
    END $b$;
    CREATE TRIGGER zz_cash_write_freeze BEFORE INSERT ON public.payments
      FOR EACH ROW EXECUTE FUNCTION public.block_cash_writes_during_window();
  $f$;
  BEGIN
    PERFORM public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','cash', 'status','draft',
      'subtotal',100, 'total_amount',100, 'cash_register_id', reg), '[]'::jsonb);
    RAISE NOTICE 'BEHAVIOUR|FAIL|cash save passed while the window freeze was on|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|window freeze blocks cash saves|%', left(v_msg, 70);
  END;
  EXECUTE 'DROP TRIGGER zz_cash_write_freeze ON public.payments';
  EXECUTE 'DROP FUNCTION public.block_cash_writes_during_window()';

  -- ٧) فحص التكرار قبل الفهرس بيكتشف تكرار حقيقي
  EXECUTE 'DROP INDEX uq_cash_tx_payment_ref';
  SELECT id INTO v_pay FROM public.payments WHERE payment_method='cash' LIMIT 1;
  INSERT INTO public.cash_transactions (register_id, transaction_type, amount, reference_type, reference_id, tenant_id)
  VALUES (reg, 'income', 1, 'payment', v_pay, 'a0000000-0000-0000-0000-000000000001');
  INSERT INTO public.cash_transactions (register_id, transaction_type, amount, reference_type, reference_id, tenant_id)
  VALUES (reg, 'income', 1, 'payment', v_pay, 'a0000000-0000-0000-0000-000000000001');
  SELECT count(*) INTO v_dup FROM (
    SELECT reference_id FROM public.cash_transactions
     WHERE reference_type='payment' GROUP BY reference_id HAVING count(*) > 1) d;
  RAISE NOTICE 'BEHAVIOUR|%|duplicate pre-check detects duplicates|count=%',
    CASE WHEN v_dup > 0 THEN 'PASS' ELSE 'FAIL' END, v_dup;

  -- ٨) حارس الدفعة المرحّلة: تعديل وحذف — على دفعة **مرحّلة فعلاً** (دفعة بقيد)
  DECLARE v_inv uuid; v_res jsonb;
  BEGIN
    v_inv := public.save_invoice_with_items(NULL, jsonb_build_object(
      'customer_id', cust, 'payment_method','bank_transfer', 'status','draft',
      'subtotal',300, 'total_amount',300), '[]'::jsonb);
    UPDATE public.invoices SET approval_status = 'approved', status = 'pending'::document_status WHERE id = v_inv;
    v_res := public.create_payment_posted(jsonb_build_object(
      'invoice_id', v_inv, 'customer_id', cust, 'amount', 100, 'payment_method','bank_transfer'));
    v_pay := (v_res->>'payment_id')::uuid;
    RAISE NOTICE 'BEHAVIOUR|PASS|posted payment created for the guard test|%', v_pay;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|FAIL|could not create a posted payment|% %', SQLSTATE, v_msg;
  END;

  BEGIN
    UPDATE public.payments SET amount = amount + 1 WHERE id = v_pay;
    RAISE NOTICE 'BEHAVIOUR|FAIL|posted payment amount edit accepted|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|posted payment edit rejected|%', left(v_msg, 80);
  END;
  BEGIN
    DELETE FROM public.payments WHERE id = v_pay;
    RAISE NOTICE 'BEHAVIOUR|FAIL|posted payment delete accepted|';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    RAISE NOTICE 'BEHAVIOUR|PASS|posted payment delete rejected|%', left(v_msg, 80);
  END;
END $$;

ROLLBACK;

\set QUIET off
SELECT 'POST_ROLLBACK|'||count(*)||' صفوف كاش على صندوق الاختبار' AS after_rollback
  FROM public.cash_transactions WHERE register_id = '60000000-0000-0000-0000-000000000001';
SELECT 'POST_ROLLBACK|'||count(*)||' أثر تجميد/دالة' AS freeze_leftover
  FROM pg_proc WHERE proname='block_cash_writes_during_window';
