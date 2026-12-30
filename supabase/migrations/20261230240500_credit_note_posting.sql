-- CREDITNOTE — an invoice's paid_amount must never move without a journal
-- Nazra ERP · 2026-12-30 · full redefinition of the measured b5 text
--
-- THE DEFECT, MEASURED
--   A credit note whose journal could not post returned success: true, ended up
--   confirmed, moved the customer balance 570 -> 470, moved the invoice paid_amount
--   0 -> 100 and payment_status pending -> partial, and produced zero journals.
--   The ledger stayed at 570 while the subledger said 470: 100 of receivables with no
--   counterpart. The cause is in the body: the journal call is wrapped in
--   `EXCEPTION WHEN OTHERS` and the function ends with a hardcoded 'success', true.
--
-- THE FIX
--   The journal call is no longer wrapped. Its result is checked, and a failure raises
--   CREDIT_NOTE_POSTING_FAILED. Because the status update, the balance update, the
--   stock reversal and the journal all live in one transaction, raising rolls all of
--   them back — nothing is half-done, and nothing has to be un-done.
--
-- WHAT IS NOT CHANGED
--   The order of the steps, the validation, the quantity ceiling, the remaining-amount
--   guard, and the stock reversal's best-effort handler. Only the journal's error
--   handling changes.
--
-- MEASURED TEXT (b5)
--   before: 5219 chars · md5(prosrc) 3a33fc82eb0ca17ba51c8aa7a3c1a96b
--   after:  5706 chars · md5(prosrc) 9c3e42c9c8db58e42fe0ee3a2772e61b
--
-- RUN IN ONE TRANSACTION: psql -1 -f this_file.

do $guard$
declare
  _cur text;
begin
  select prosrc into _cur from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'confirm_credit_note';

  if _cur is null then
    raise exception 'CREDITNOTE: public.confirm_credit_note does not exist.';
  end if;
  if md5(_cur) = '9c3e42c9c8db58e42fe0ee3a2772e61b' then
    raise notice 'CREDITNOTE: already the AFTER text — nothing to do.';
  elsif md5(_cur) <> '3a33fc82eb0ca17ba51c8aa7a3c1a96b' then
    raise exception 'CREDITNOTE TEXT MISMATCH: prosrc md5 is %, expected 3a33fc82eb0ca17ba51c8aa7a3c1a96b (measured b5) or 9c3e42c9c8db58e42fe0ee3a2772e61b (after). Nothing was applied.', md5(_cur);
  end if;
end
$guard$;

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
  -- السقف على مجموع سطور الإشعار لنفس بند البيع، مش على كل سطر لوحده.
  -- الترتيب ثابت (product_id) عشان قفلين ما يتقاطعوش بالعكس فيعملوا deadlock.
  FOR v_item IN SELECT product_id, SUM(quantity) AS quantity
                  FROM public.credit_note_items
                 WHERE credit_note_id = p_credit_note_id
                 GROUP BY product_id
                 ORDER BY product_id LOOP
    PERFORM 1 FROM public.invoice_items ii
      WHERE ii.invoice_id = v_cn.invoice_id AND ii.product_id = v_item.product_id
      ORDER BY ii.id
      FOR UPDATE;

    SELECT COALESCE(SUM(ii.quantity), 0) INTO v_sold
      FROM public.invoice_items ii
     WHERE ii.invoice_id = v_cn.invoice_id AND ii.product_id = v_item.product_id;

    -- بند بيع مش موجود في الفاتورة: مفيش سقف يُقارن بيه، فالطلب مرفوض صراحة.
    IF v_sold = 0 THEN
      RAISE EXCEPTION 'RETURN_ITEM_NOT_SOLD: الصنف % مش موجود في الفاتورة %',
        v_item.product_id, v_cn.invoice_id USING ERRCODE = 'check_violation';
    END IF;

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

  -- CREDIT_NOTE_POSTING: الترحيل مش best-effort. أي فشل بيرفع، والمعاملة كلها بترجع:
  -- مفيش إشعار مؤكد، ولا رصيد عميل اتحرك، ولا paid_amount اتغيّر (التريجر بيشتغل على
  -- تغيير الحالة، والحالة بترجع مع المعاملة)، ولا حركة مخزون فضلت.
  v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);

  IF coalesce((v_journal_result->>'success')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'CREDIT_NOTE_POSTING_FAILED: % — %',
        coalesce(v_journal_result->>'error', 'unknown'),
        coalesce(v_journal_result->>'message', 'no message')
      USING ERRCODE = 'P0001',
            HINT = 'الإشعار فضل مسودة، ومفيش أي أثر محاسبي أو مخزني اتسجل.';
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$;

do $check$
declare
  _cur text;
begin
  select prosrc into _cur from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'confirm_credit_note';

  if md5(_cur) <> '9c3e42c9c8db58e42fe0ee3a2772e61b' then
    raise exception 'CREDITNOTE CHECK: prosrc md5 is %, expected %', md5(_cur), '9c3e42c9c8db58e42fe0ee3a2772e61b';
  end if;
  if length(_cur) <> 5706 then
    raise exception 'CREDITNOTE CHECK: prosrc length is %, expected %', length(_cur), 5706;
  end if;
  if length(_cur) < 5219 then
    raise exception 'CREDITNOTE CHECK: the body got shorter than the measured text — code was lost.';
  end if;
  if position('CREDIT_NOTE_POSTING_FAILED' in _cur) = 0 then
    raise exception 'CREDITNOTE CHECK: the failure path is not there.';
  end if;
  raise notice 'CREDITNOTE: applied — % chars, md5 %', length(_cur), md5(_cur);
end
$check$;
