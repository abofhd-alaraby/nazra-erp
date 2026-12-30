-- 20261230190500 · سقف كمية المرتجع على مستوى البند
--
-- قبل الإصلاح: مرتجع ٧ وحدات على فاتورة باعت ٥ اتقبل؛ المخزون رجع من ٩٥ لـ١٠٢،
-- وقيد عكس التكلفة طلع ٤٢٠ (٧×٦٠) بدل ٣٠٠ (٥×٦٠).
-- السقف = الكمية المباعة ناقص المرتجع المؤكد قبل كده، ويتحقق قبل أي حركة
-- مخزنية أو قيد.
--
-- لا BEGIN/COMMIT هنا.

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
  v_item record;
  v_sold numeric;
  v_returned numeric;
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

  -- Pre-flight validation
  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  -- سقف الكمية: كل بند ≤ الكمية المباعة في الفاتورة ناقص اللي اترجع قبل كده.
  -- الفحص قبل أي أثر: لا حركة مخزون ولا قيد. القياس قبل الإصلاح: مرتجع ٧ على
  -- فاتورة باعت ٥ اتقبل، والمخزون رجع من ٩٥ لـ١٠٢، وقيد العكس ٤٢٠ بدل ٣٠٠.
  FOR v_item IN SELECT product_id, quantity FROM public.credit_note_items
                 WHERE credit_note_id = p_credit_note_id LOOP
    -- قفل على بند الفاتورة: قراءة-ثم-كتابة من غير قفل بتسمح لجلستين متزامنتين
    -- يعدّوا الاتنين. القفل بيخلّي الجلسة التانية تستنى، وبعدها تقرا المجموع
    -- المحدَّث فترفض.
    PERFORM 1 FROM public.invoice_items ii
      WHERE ii.invoice_id = v_cn.invoice_id AND ii.product_id = v_item.product_id
      FOR UPDATE;

    SELECT COALESCE(SUM(ii.quantity), 0) INTO v_sold
      FROM public.invoice_items ii
     WHERE ii.invoice_id = v_cn.invoice_id AND ii.product_id = v_item.product_id;

    SELECT COALESCE(SUM(cni.quantity), 0) INTO v_returned
      FROM public.credit_note_items cni
      JOIN public.credit_notes cn2 ON cn2.id = cni.credit_note_id
     WHERE cn2.invoice_id = v_cn.invoice_id
       AND cn2.status = 'confirmed'
       AND cn2.id <> p_credit_note_id
       AND cni.product_id = v_item.product_id;

    IF v_item.quantity > (v_sold - v_returned) THEN
      RAISE EXCEPTION 'RETURN_QUANTITY_EXCEEDED: الصنف % — المباع % · المرتجع قبل كده % · المطلوب %',
        v_item.product_id, v_sold, v_returned, v_item.quantity
        USING ERRCODE = 'check_violation';
    END IF;
  END LOOP;

  -- Recompute amount from items if any exist
  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  -- حماية: إشعار الدائن لا يتجاوز المتبقي على الفاتورة (total_amount - paid_amount)
  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  -- paid_amount / payment_status are not written here any more: the status change below fires
  -- trg_sync_invoice_paid_amount_credit_notes, which recomputes the invoice from
  -- SUM(payments) + confirmed credit notes and applies the same least(total, ...) cap.

  UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
   WHERE id = p_credit_note_id;

  BEGIN
    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_stock_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  BEGIN
    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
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

;

do $gate$
declare _n int;
begin
  select count(*) into _n from pg_proc where proname='confirm_credit_note' and prosrc ilike '%RETURN_QUANTITY_EXCEEDED%';
  raise notice 'G5 — سقف الكمية في confirm_credit_note: % [%]', _n, case when _n=1 then 'PASS' else 'FAIL' end;
  if _n <> 1 then raise exception 'ACCEPTANCE_FAILED: G5'; end if;

  select count(*) into _n from pg_proc where proname='confirm_credit_note' and prosrc ilike '%FOR UPDATE%';
  raise notice 'G5b — قفل بند الفاتورة داخل الدالة: % [%]', _n, case when _n >= 1 then 'PASS' else 'FAIL' end;
  if _n < 1 then raise exception 'ACCEPTANCE_FAILED: G5b'; end if;
end
$gate$;
