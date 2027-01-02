-- =====================================================================
-- DEC9 — cancel_credit_note: إيقاف تلويث المخزون الصامت عند إلغاء إشعار دائن
-- المقيس: القصّ عند صفر بيخلي رصيد المخزون صفر وحركة الصرف بالكمية الكاملة،
-- فالصف والحركة يختلفوا، والنداء بيرجّع نجاح.
-- التغيير: LEAST(quantity, quantity - qty) — النقص يبان، والحارس يرفض،
-- والمعالج الموجود (EXCEPTION WHEN OTHERS + log_posting_failure + success:false)
-- بيحوّل الرفض لفشل معلن. باقي الجسم بايت ببايت من المنشورة (2892 / ab537ba1).
-- مفيش begin/commit جوه الملف.
-- =====================================================================
do $pre$
declare _len int; _md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'cancel_credit_note';
  if _len is distinct from 2892 or _md5 is distinct from 'ab537ba1905ceb77910e51ab5a815a45' then
    raise exception 'DEC9 ABORTED: النص على القاعدة % حرف / % — المتوقع 2892 / ab537ba1…. مفيش تغيير.', _len, _md5;
  end if;
  raise notice 'DEC9 preflight: % حرف / % — مطابق لنص المنشورة.', _len, _md5;
end $pre$;

CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_credit_note_id uuid)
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
  v_item record;
  v_wh uuid;
  v_journal_result jsonb;
BEGIN
  PERFORM set_config('app.writer', 'cancel_credit_note', true);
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
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Already cancelled'; END IF;

  BEGIN
    IF v_cn.status = 'confirmed' THEN
      SELECT id INTO v_wh FROM public.warehouses
      WHERE tenant_id = v_tenant AND is_active = true ORDER BY created_at ASC LIMIT 1;

      IF v_wh IS NOT NULL THEN
        FOR v_item IN SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id LOOP
          UPDATE public.product_stock
          SET quantity = LEAST(quantity, quantity - v_item.quantity::int), updated_at = now()
          -- DEC9: القصّ عند صفر كان بيخلي الصف يقول صفر والحركة تقول الكمية الكاملة،
          -- فالمخزون يتلوّث والنداء يرجّع نجاح. LEAST بيسيب النقص يبان، والحارس
          -- nz_stock_guard بيرفض، والمعالج بيحوّل الرفض لـsuccess:false مسجّل.
          WHERE product_id = v_item.product_id
            AND warehouse_id = v_wh
            AND tenant_id = v_tenant
            AND COALESCE(variant_id::text, '') = COALESCE(v_item.variant_id::text, '');

          INSERT INTO public.stock_movements (
            product_id, variant_id, from_warehouse_id, movement_type, quantity,
            reference_type, reference_id, tenant_id, created_by, notes
          ) VALUES (
            v_item.product_id, v_item.variant_id, v_wh, 'out', v_item.quantity::int,
            'credit_note_cancel', p_credit_note_id, v_tenant, v_user,
            'Reverse of cancelled credit note'
          );
        END LOOP;
      END IF;

      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
      IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
        RAISE EXCEPTION 'REVERSAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
      END IF;
    END IF;

    UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
    WHERE id = p_credit_note_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'cancel_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CANCEL_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;

$function$
;
do $post$
declare _len int; _md5 text; _src text;
begin
  select length(p.prosrc), md5(p.prosrc), p.prosrc into _len, _md5, _src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'cancel_credit_note';
  if _src not like '%DEC9%' then raise exception 'DEC9 POST-CHECK FAILED: التعديل مش في الجسم'; end if;
  if _src like '%GREATEST(0%' then raise exception 'DEC9 POST-CHECK FAILED: القصّ لسه موجود'; end if;
  if _src not like '%log_posting_failure%' then raise exception 'DEC9 POST-CHECK FAILED: مسار التسجيل ضاع'; end if;
  raise notice 'DEC9 post-check: % حرف / %', _len, _md5;
end $post$;
