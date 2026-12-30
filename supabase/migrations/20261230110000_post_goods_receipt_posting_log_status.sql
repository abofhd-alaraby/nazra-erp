-- 20261230110000_post_goods_receipt_posting_log_status.sql
-- السبب المقيس: post_goods_receipt بيكتب status='success' في document_posting_log،
-- والقيد dpl_status_allowed بيسمح بـ(posted, failed, unknown, saved_not_posted, corrected, skipped).
-- فكل استلام بضاعة بيفشل عند التسجيل: new row ... violates check constraint "dpl_status_allowed".
-- الغلط في الدالة مش في القيد، والدليل من جوّه الدالة نفسها:
--   · فرع الفشل فيها بيكتب 'failed' — قيمة مسموحة.
--   · فرع التجاوز بيكتب 'skipped' — قيمة مسموحة.
--   · فرع النجاح وحده بيكتب 'success' — القيمة الوحيدة اللي القيد مش بيقبلها.
-- وكمان post_document_atomic (المسار الأحدث) بيسجل 'posted' لنفس المعنى.
-- فالصح إن الدالة تكتب 'posted'. التغيير: كلمة واحدة في سطر واحد، والجسم نفسه من pg_get_functiondef.

CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
--
-- + نصف ناقص في نفس الملف (مقيس 2026-12-30 على بناء `main` + حزمة خريطة الترحيل):
--   post_delivery_note بتكتب نفس القيمة 'success' في نفس العمود، بنفس النتيجة:
--   كل إذن تسليم بيرمي dpl_status_allowed ويرجع draft من غير قيد ولا حركة مخزون.
--   الإصلاح في نفس المكان: الكلمة اللي في فرع النجاح بقت 'posted'، والجسم نفسه من pg_get_functiondef.
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _journal_res jsonb;
  _journal_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN RETURN jsonb_build_object('success', false, 'error', 'no_items'); END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.goods_receipts
    SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_goods_receipt(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  _journal_id := (_journal_res->>'journal_id')::uuid;

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, _journal_id,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'posted' END,
          _journal_res->>'reason',
          (_journal_res->>'total')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id,
    'items_processed', _items_count, 'journal', _journal_res);
END $function$;

CREATE OR REPLACE FUNCTION public.post_delivery_note(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _warnings int;
  _journal_res jsonb;
BEGIN
  PERFORM set_config('app.writer', 'post_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status NOT IN ('draft','in_transit') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.delivery_note_items WHERE delivery_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.delivery_notes
    SET status = 'delivered', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_delivery_note(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE table_name = 'delivery_notes' AND operation = 'stock_warning' AND record_id = p_id
    AND created_at > now() - interval '5 seconds';

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number,
          (_journal_res->>'journal_id')::uuid,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'posted' END,
          _journal_res->>'reason',
          (_journal_res->>'total_cost')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count,
                            'stock_warnings', _warnings, 'journal', _journal_res);
END $function$;


-- بوابة: مفيش كاتب في document_posting_log بيطلع قيمة برّه عقد dpl_status_allowed.
do $$
declare
  _bad text;
begin
  select string_agg(p.proname, ', ') into _bad
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.prosrc like '%document_posting_log%'
     and p.prosrc ~* '''success''[[:space:]]*END';
  if _bad is not null then
    raise exception 'GATE FAILED: كاتب في document_posting_log بيطلع ''success'': %', _bad;
  end if;
end $$;
