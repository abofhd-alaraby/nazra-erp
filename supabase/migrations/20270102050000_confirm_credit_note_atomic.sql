-- 20270102050000 · confirm_credit_note: التأكيد والقيد يا الاتنين يا ولا واحد
--
-- العيب (مقيس على بناء من 83a668ff): الدالة بتأكد الإشعار الأول، وبعدين بتلف
-- نداء المخزون ونداء القيد كل واحد في BEGIN…EXCEPTION بيسجّل الفشل في متغيّر
-- ويرجع success: true في الآخر. النتيجة: إشعار بيتأكد وبيفضل بلا قيد،
-- والعميل بياخد إشعار مرتجع مش مسجّل في الدفاتر.
-- (شوفناه فعلًا: journal = {"success": false, "error": "...valid_entry_amounts..."}
--  وsuccess: true في نفس الرد.)
--
-- الإصلاح: التعريف المنشور — الحالة والمخزون والقيد في معاملة فرعية واحدة،
-- وأي فشل فيها بيرجّع success: false والإشعار ما بيتأكدش.
-- التعريف متسحب من المنشورة بـpg_get_functiondef، مش مكتوب من الذاكرة.
--
-- أثر مقصود: إشعار في مستأجر بلا مخزن هيتأكد؟ لأ — reverse_stock_for_credit_note
-- بترجع no_warehouse_for_tenant، وده بقى فشل تأكيد، مش فشل صامت.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_items_total numeric;
  v_validation jsonb;
  v_journal_result jsonb;
  v_stock_result jsonb;
  v_remaining numeric;
BEGIN
  PERFORM set_config('app.writer', 'confirm_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
    WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'confirmed' THEN RAISE EXCEPTION 'Already confirmed'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot confirm cancelled note'; END IF;

  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  -- تغيير الحزمة (أ): الحالة والمخزون والقيد معاملة فرعية واحدة.
  BEGIN
    UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
     WHERE id = p_credit_note_id;

    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_stock_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'STOCK_REVERSAL_FAILED: %', v_stock_result::text USING ERRCODE = 'P0001';
    END IF;

    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'JOURNAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- سطر الفشل بره المعاملة الفرعية (اللي اترجعت)، وبلا EXCEPTION حوالين الكتابة نفسها
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'confirm_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CONFIRM_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE,
      'stock', v_stock_result, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$
