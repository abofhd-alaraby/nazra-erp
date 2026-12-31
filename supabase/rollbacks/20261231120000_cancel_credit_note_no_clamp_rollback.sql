-- 20261231120000_cancel_credit_note_no_clamp_rollback.sql
--
-- بيرجّع public.cancel_credit_note لنصها المنشور حرفيًا:
--   def_md5 = 0f06df47bfb3560814ed7bf5888c6ace | def_len = 3072
-- ده النص اللي على القاعدة المنشورة قبل الإصلاح، مش نص أقدم من الريبو.
-- التراجع مغلّف في معاملة واحدة: أي فشل بيرجّع الحالة كلها.

BEGIN;

DO $$ BEGIN
  RAISE NOTICE 'cancel-credit-note-no-clamp rollback | db=% | user=%', current_database(), current_user;
END $$;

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
          SET quantity = GREATEST(0, quantity - v_item.quantity::int), updated_at = now()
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
$function$;


DO $$
DECLARE
  v_md5 text;
  v_len int;
BEGIN
  SELECT md5(pg_get_functiondef(p.oid)), length(pg_get_functiondef(p.oid))
    INTO v_md5, v_len
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'cancel_credit_note';

  IF v_md5 IS DISTINCT FROM '0f06df47bfb3560814ed7bf5888c6ace' THEN
    RAISE EXCEPTION 'ROLLBACK_FINGERPRINT_MISMATCH: md5=% len=%', v_md5, v_len;
  END IF;

  RAISE NOTICE 'rollback fingerprint ok | md5=% | len=%', v_md5, v_len;
END $$;

COMMIT;
