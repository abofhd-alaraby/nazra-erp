-- 20261231120000_cancel_credit_note_no_clamp.sql
--
-- العطل: cancel_credit_note بتقصّ رصيد المخزون عند الصفر
--   SET quantity = GREATEST(0, quantity - v_item.quantity::int)
-- لو كمية الإلغاء أكبر من المتاح، الحركة بتتسجل بالكمية الكاملة والرصيد بيقف عند صفر:
-- فرق الكمية بيختفي بلا خطأ، والدالة بترجع success=true. نفس الشيء لما صف المخزون مايكونش
-- موجود أصلًا: UPDATE بيصيب صفر صفوف، والحركة بتتسجل برضه، والدالة بترجع success=true.
--
-- النص المنشور اللي اتبنى عليه الإصلاح:
--   public.cancel_credit_note(p_credit_note_id uuid)
--   def_md5 = 0f06df47bfb3560814ed7bf5888c6ace | def_len = 3072
-- الإصلاح بيغيّر بلوك خصم المخزون بس. باقي الجسم حرفيًا زي المنشور.
--
-- الحالة: عطل كامن — النص المنشور فيه القص، والبيانات مابيّنش إنه ضرب لسه.
-- التراجع: supabase/rollbacks/20261231120000_cancel_credit_note_no_clamp_rollback.sql
-- (بيرجّع نص المنشور حرفيًا، مش نص أقدم منه.)

DO $$ BEGIN
  RAISE NOTICE 'cancel-credit-note-no-clamp execute | db=% | user=%', current_database(), current_user;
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
  v_stock_qty int;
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
          -- صف المخزون بيتقرأ مقفول الأول. مفيش صف = رفض ظاهر، مش UPDATE على صفر صفوف.
          SELECT ps.quantity INTO v_stock_qty
          FROM public.product_stock ps
          WHERE ps.product_id = v_item.product_id
            AND ps.warehouse_id = v_wh
            AND ps.tenant_id = v_tenant
            AND COALESCE(ps.variant_id::text, '') = COALESCE(v_item.variant_id::text, '')
          FOR UPDATE;

          IF NOT FOUND THEN
            RAISE EXCEPTION 'STOCK_ROW_MISSING: مفيش صف مخزون للمنتج % في المخزن %', v_item.product_id, v_wh
              USING ERRCODE = 'P0001';
          END IF;

          -- المتاح أقل من كمية الإلغاء = رفض ظاهر. القص عند الصفر بيسيب فرق مخفي.
          IF v_stock_qty < v_item.quantity::int THEN
            RAISE EXCEPTION 'STOCK_SHORTFALL: المتاح % أقل من كمية الإلغاء % للمنتج %', v_stock_qty, v_item.quantity::int, v_item.product_id
              USING ERRCODE = 'P0001';
          END IF;

          UPDATE public.product_stock
          SET quantity = v_stock_qty - v_item.quantity::int, updated_at = now()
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
