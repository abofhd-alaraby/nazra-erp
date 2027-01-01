-- H13 · بوابة المطابقة الثلاثية لفاتورة الشراء
-- الكائنات: purchase_invoices (عمود جديد) · compute_three_way_matching · post_purchase_invoice
-- مفيش حذف صفوف · مفيش تغيير في أي رقم مالي قائم · الـ24 فاتورة المرحلة مش هتتلمس
-- الحدود: كمية = صفر تفاوت · سعر = 2% · تجاوز موثّق في approval_requests بـconsumed_at

-- ١) الربط الصريح بين فاتورة الشراء والاستلام
alter table public.purchase_invoices
  add column if not exists goods_receipt_id uuid;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'pinv_goods_receipt_fk') then
    alter table public.purchase_invoices
      add constraint pinv_goods_receipt_fk
      foreign key (goods_receipt_id) references public.goods_receipts(id) on delete set null;
  end if;
end $$;

comment on column public.purchase_invoices.goods_receipt_id is
  'الاستلام المطابق — بيتحدد آليًا وقت الترحيل لو فيه استلام واحد مرحّل لأمر الشراء. NULL = مفيش مطابقة (يحتاج تجاوز موثّق).';

-- ١ب) التريجر لازم يشتغل على العمودين: الترحيل بيكتب goods_receipt_id،
-- وأي تحديث مباشر للعمود لازم يعدّي على الحماية كمان.
drop trigger if exists trg_pinv_matching on public.purchase_invoices;
create trigger trg_pinv_matching
  before update of status, goods_receipt_id on public.purchase_invoices
  for each row execute function public.compute_three_way_matching();

-- ٢) المطابقة: من تسمية لبوابة
CREATE OR REPLACE FUNCTION public.compute_three_way_matching()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _override   boolean := false;
  _gr_count   int := 0;
  _gr_id      uuid;
  _it         record;
  _received   numeric;
  _gr_cost    numeric;
  _inv_unit   numeric;
  _gr_unit    numeric;
  _qty_bad    text[] := ARRAY[]::text[];
  _price_bad  text[] := ARRAY[]::text[];
  _v          text;
BEGIN
  IF NOT (OLD.status = 'draft' AND NEW.status = 'posted') THEN
    -- خارج مسار الترحيل: goods_receipt_id ملك البوابة، مش ملك أي تحديث تاني.
    NEW.goods_receipt_id := OLD.goods_receipt_id;
    RETURN NEW;
  END IF;

  -- تجاوز موثّق: سطر معتمد ولسه ما استُخدمش لنفس الفاتورة
  SELECT EXISTS (
    SELECT 1 FROM public.approval_requests ar
     WHERE ar.entity_id = NEW.id
       AND ar.request_type = 'purchase_invoice_matching_override'
       AND ar.status = 'approved'
       AND ar.consumed_at IS NULL
       AND ar.tenant_id = NEW.tenant_id
  ) INTO _override;

  -- (١) فاتورة بلا أمر شراء: تترحّل بس بسبب مسجّل
  IF NEW.purchase_order_id IS NULL THEN
    NEW.matching_status  := 'no_receipt';
    NEW.approval_required := true;
    IF NOT _override THEN
      RAISE EXCEPTION 'MATCHING_OVERRIDE_REQUIRED: فاتورة الشراء % بلا أمر شراء — الترحيل محتاج تجاوز معتمد وسبب مسجّل في approval_requests (request_type = purchase_invoice_matching_override)',
        COALESCE(NEW.invoice_number, NEW.id::text) USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  -- (٢) استلامات أمر الشراء
  SELECT count(*), (array_agg(g.id))[1] INTO _gr_count, _gr_id
    FROM public.goods_receipts g
   WHERE g.purchase_order_id = NEW.purchase_order_id
     AND g.tenant_id = NEW.tenant_id
     AND g.status = 'posted';

  IF _gr_count = 0 THEN
    NEW.matching_status  := 'no_receipt';
    NEW.approval_required := true;
    IF NOT _override THEN
      RAISE EXCEPTION 'MATCHING_OVERRIDE_REQUIRED: أمر الشراء % مالوش استلام مرحّل — الترحيل محتاج تجاوز معتمد',
        NEW.purchase_order_id USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  -- تثبيت الاستلام: واحد بس يعني مطابقة بلا تخمين. أكتر من واحد = NULL (مش بنخمّن)
  NEW.goods_receipt_id := CASE WHEN _gr_count = 1 THEN _gr_id ELSE NULL END;

  -- (٣) المقارنة بند ببند
  FOR _it IN
    SELECT ii.product_id,
           COALESCE(ii.variant_id,'00000000-0000-0000-0000-000000000000'::uuid) AS vk,
           SUM(ii.quantity)    AS qty,
           CASE WHEN SUM(ii.quantity) > 0 THEN SUM(ii.total_price)/SUM(ii.quantity) END AS unit_price
      FROM public.purchase_invoice_items ii
     WHERE ii.invoice_id = NEW.id
     GROUP BY 1,2
  LOOP
    SELECT COALESCE(SUM(gri.received_qty),0),
           COALESCE(SUM(gri.received_qty * gri.unit_cost),0)
      INTO _received, _gr_cost
      FROM public.goods_receipt_items gri
      JOIN public.goods_receipts g ON g.id = gri.receipt_id
     WHERE g.purchase_order_id = NEW.purchase_order_id
       AND g.tenant_id = NEW.tenant_id
       AND g.status = 'posted'
       AND gri.product_id = _it.product_id
       AND COALESCE(gri.variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = _it.vk;

    -- الكمية: صفر تفاوت. كمية مختلفة = بضاعة مش موجودة أو مش مستلمة.
    IF _it.qty IS DISTINCT FROM _received THEN
      _qty_bad := _qty_bad || format('صنف %s: الفاتورة %s · المستلم %s', _it.product_id, _it.qty, _received);
    END IF;

    -- السعر: 2% على سعر الوحدة المستلمة
    IF _received > 0 AND _it.qty > 0 THEN
      _inv_unit := _it.unit_price;
      _gr_unit  := _gr_cost / _received;
      IF _gr_unit > 0 AND abs(_inv_unit - _gr_unit) > _gr_unit * 0.02 THEN
        _price_bad := _price_bad || format('صنف %s: سعر الفاتورة %s · سعر الاستلام %s · الفرق %s%%',
          _it.product_id, round(_inv_unit,2), round(_gr_unit,2),
          round(abs(_inv_unit - _gr_unit) / _gr_unit * 100, 2));
      END IF;
    END IF;
  END LOOP;

  IF array_length(_qty_bad,1) > 0 THEN
    NEW.matching_status := CASE WHEN EXISTS (
      SELECT 1 FROM public.purchase_invoice_items ii
       WHERE ii.invoice_id = NEW.id
         AND ii.quantity > COALESCE((SELECT SUM(gri.received_qty) FROM public.goods_receipt_items gri
                                       JOIN public.goods_receipts g ON g.id = gri.receipt_id
                                      WHERE g.purchase_order_id = NEW.purchase_order_id
                                        AND g.status='posted' AND g.tenant_id=NEW.tenant_id
                                        AND gri.product_id = ii.product_id), 0)
    ) THEN 'over_received' ELSE 'under_received' END;
    NEW.approval_required := true;
    IF NOT _override THEN
      RAISE EXCEPTION 'MATCHING_QTY_MISMATCH: % — الترحيل مرفوض (التفاوت المسموح في الكمية صفر). تجاوز معتمد وسبب مسجّل مطلوب', array_to_string(_qty_bad, ' · ')
        USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  IF array_length(_price_bad,1) > 0 THEN
    NEW.matching_status  := 'matched';
    NEW.approval_required := true;
    IF NOT _override THEN
      RAISE EXCEPTION 'MATCHING_PRICE_MISMATCH: % — الترحيل مرفوض (التفاوت المسموح في السعر 2%%). تجاوز معتمد وسبب مسجّل مطلوب', array_to_string(_price_bad, ' · ')
        USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  NEW.matching_status  := 'matched';
  NEW.approval_required := false;
  RETURN NEW;
END
$function$;

-- ٣) الترحيل: يستقبل رفض البوابة كنتيجة صادقة، ويستهلك التجاوز بعد النجاح
CREATE OR REPLACE FUNCTION public.post_purchase_invoice(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _is_admin boolean;
  _journal jsonb;
BEGIN
  PERFORM set_config('app.writer', 'post_purchase_invoice', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'purchase_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.purchase_invoices WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.purchase_invoice_items WHERE invoice_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- Three-way match guard: a PO-backed invoice cannot post without a posted goods receipt.
  IF _row.purchase_order_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.goods_receipts g
      WHERE g.purchase_order_id = _row.purchase_order_id
        AND g.tenant_id = _tenant
        AND g.status = 'posted'
    ) THEN
      RETURN jsonb_build_object(
        'success', false,
        'error', 'no_goods_receipt',
        'message', 'لا يمكن ترحيل فاتورة مشتريات مرتبطة بأمر شراء بدون إيصال استلام مرحّل لنفس الأمر'
      );
    END IF;
  END IF;

  -- بوابة المطابقة: رفض البوابة بيتحوّل لنتيجة صادقة، مش استثناء خام
  BEGIN
    UPDATE public.purchase_invoices
    SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;
  EXCEPTION WHEN raise_exception THEN
    RETURN jsonb_build_object(
      'success', false,
      'error', 'MATCHING_FAILED',
      'message', SQLERRM,
      'sqlstate', SQLSTATE
    );
  END;

  -- التجاوز استُخدم — سطر واحد لفاتورة واحدة، ومش بيتعاد
  UPDATE public.approval_requests
     SET consumed_at = now()
   WHERE entity_id = p_id
     AND request_type = 'purchase_invoice_matching_override'
     AND status = 'approved'
     AND consumed_at IS NULL
     AND tenant_id = _tenant;

  _journal := public.create_journal_for_purchase_invoice(p_id);
  IF COALESCE((_journal->>'success')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'JOURNAL_FAILED: %', COALESCE(_journal->>'error','unknown');
  END IF;

  SELECT * INTO _row FROM public.purchase_invoices WHERE id = p_id;

  _is_admin := has_role(auth.uid(), 'admin'::app_role);

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', p_id,
    'matching_status', _row.matching_status,
    'approval_required', _row.approval_required,
    'goods_receipt_id', _row.goods_receipt_id,
    -- auto_approved يعني «اتعتمدت من غير تدخل بشري». فاتورة اتخطّت بتجاوز مش أوتوماتيك.
    'auto_approved', NOT _row.approval_required,
    'overridden', EXISTS (SELECT 1 FROM public.approval_requests ar
                           WHERE ar.entity_id = p_id
                             AND ar.request_type = 'purchase_invoice_matching_override'
                             AND ar.consumed_at IS NOT NULL),
    'journal', _journal
  );
END
$function$;
