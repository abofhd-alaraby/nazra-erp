-- 20261210150000_fix_e04_stock_reversal_must_not_be_silent.sql · sha256(lines 2..N) = aba523c33f28152470f1e797027ddbce6086d275a25403dc8855fde4911e0aee
BEGIN;

CREATE OR REPLACE FUNCTION public.reverse_stock_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cn RECORD;
  _item RECORD;
  _wh uuid;
  _count int := 0;
BEGIN
  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  IF _cn.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  -- Pick first active warehouse for tenant
  SELECT id INTO _wh FROM public.warehouses
  WHERE tenant_id = _cn.tenant_id AND is_active = true
  ORDER BY created_at ASC LIMIT 1;

  IF _wh IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_warehouse_for_tenant');
  END IF;

  FOR _item IN
    SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = _credit_note_id
  LOOP
    -- Upsert product_stock (add returned quantity)
    INSERT INTO public.product_stock (product_id, variant_id, warehouse_id, quantity, tenant_id)
    VALUES (_item.product_id, _item.variant_id, _wh, _item.quantity::int, _cn.tenant_id)
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

    -- Log movement: mandatory. Until 2026-12-10 this INSERT sat inside a
    -- BEGIN ... EXCEPTION ... END block that swallowed every error, so a failed movement
    -- was invisible, product_stock had already moved above, and the caller got success = true.
    INSERT INTO public.stock_movements (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes)
    VALUES (_cn.tenant_id, _item.product_id, _item.variant_id, _wh, 'in', _item.quantity::int, 'credit_note', _credit_note_id,
            'مرتجع رقم: ' || _cn.credit_note_number);

    _count := _count + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'items_returned', _count, 'warehouse_id', _wh);
END;
$function$;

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

  -- Pre-flight validation
  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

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

  -- A confirmed credit note whose stock was never returned leaves stock and the ledger apart.
  -- This check sits outside the handler above on purpose: the handler captures the message,
  -- this raises after it, and the whole confirm rolls back so the note stays 'draft'.
  IF COALESCE((v_stock_result->>'success')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'STOCK_REVERSAL_FAILED: تعذّر إرجاع المخزون لإشعار الدائن % — %',
      p_credit_note_id, COALESCE(v_stock_result->>'error', v_stock_result::text)
      USING ERRCODE = 'P0001',
        HINT = 'اتلغى التأكيد بالكامل والإشعار فضل مسودة: مفيش إشعار مؤكد بمخزون غير مرتجع.';
  END IF;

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
$function$;

do $v$
declare v text; n int;
begin
  select md5(prosrc) into v from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
   where n2.nspname = 'public' and p.proname = 'reverse_stock_for_credit_note';
  if v is distinct from '1ecfe1cb24462a6e9da566fab24d5324' then
    raise exception 'VERIFY reverse_stock_for_credit_note: md5(prosrc) = %', coalesce(v, 'MISSING');
  end if;

  select count(*) into n from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace,
       regexp_split_to_table(p.prosrc, E'\n') l
   where n2.nspname = 'public' and p.proname = 'reverse_stock_for_credit_note'
     and trim(l) = 'EXCEPTION WHEN OTHERS THEN NULL;';
  if n <> 0 then
    raise exception 'VERIFY reverse_stock_for_credit_note: % swallowed-error handler(s) still in the body', n;
  end if;

  select md5(prosrc) into v from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
   where n2.nspname = 'public' and p.proname = 'confirm_credit_note';
  if v is distinct from 'e7fece8b3d691e7b155d5ab8a7b33ffd' then
    raise exception 'VERIFY confirm_credit_note: md5(prosrc) = %', coalesce(v, 'MISSING');
  end if;

  select count(*) into n from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
   where n2.nspname = 'public' and p.proname = 'confirm_credit_note'
     and p.prosrc like '%STOCK_REVERSAL_FAILED%';
  if n <> 1 then
    raise exception 'VERIFY confirm_credit_note: the STOCK_REVERSAL_FAILED check is missing';
  end if;

  raise notice 'VERIFY ok: reverse_stock_for_credit_note + confirm_credit_note match the file exactly';
end
$v$;

COMMIT;
