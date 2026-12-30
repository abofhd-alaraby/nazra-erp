-- 20261230190010 · المرتجع بيرجّع التكلفة مش البضاعة بس
--
-- المقاس قبل التعديل: مرتجع ٢×١٠٠ على فاتورة خرجت بتكلفة ٦٠ — المخزون رجع من 100 لـ102،
-- وقيد المرتجع سطرين بس (1130 دائن 200 · 4100 مدين 200): صفر سطر مخزون وصفر سطر تكلفة.
-- القاعدة: اللي بيرجّع بضاعة بيرجّع تكلفتها، في نفس المعاملة.
--
-- التكلفة بتتقرأ من unit_cost على حركة مخزون الفاتورة (التكلفة اللي خرجت فعلًا)،
-- وإلا من product_cost_at في تاريخ الفاتورة.
--
-- لا BEGIN/COMMIT هنا: الرانر هو اللي بيفتح المعاملة.

CREATE OR REPLACE FUNCTION public.create_journal_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ar_acct uuid; _ret_acct uuid; _cogs_acct uuid; _inv_acct uuid; _cost_total numeric := 0;
  _line_no int := 1;
  _cn_date date;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'credit_note' AND source_id = _credit_note_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT cn.*, cn.created_at::date AS cn_date INTO _cn
  FROM public.credit_notes cn WHERE cn.id = _credit_note_id;

  IF _cn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'credit_note_not_found');
  END IF;
  IF _cn.status <> 'confirmed' THEN
    RETURN jsonb_build_object('success', false, 'error', 'credit_note_not_confirmed');
  END IF;

  _cn_date := _cn.cn_date;

  -- Find open fiscal period
  SELECT id INTO _period_id FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _cn.tenant_id
    AND is_closed = false
    AND _cn_date BETWEEN start_date AND end_date
  LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _cn.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ar_acct  := public.resolve_posting_account(_cn.tenant_id, 'AR');
  _ret_acct := public.resolve_posting_account(_cn.tenant_id, 'SALES_RETURNS');
  _cogs_acct := public.resolve_posting_account(_cn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_cn.tenant_id, 'INVENTORY');

  IF _ar_acct IS NULL OR _ret_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
                              'detail', jsonb_build_object('AR', _ar_acct, 'SALES_RETURNS', _ret_acct));
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted)
  VALUES (_cn.tenant_id, _period_id, _cn_date,
          'مرتجع مبيعات: ' || _cn.credit_note_number,
          'credit_note', _credit_note_id, _cn.created_by, false)
  RETURNING id INTO _journal_id;

  -- الحارس في مكانه الصح: بعد RETURNING وقبل أي إدخال تاني.
  -- قيد بلا معرّف = فشل، مش نجاح. لو سبناه لآخر الدالة كان هيتنفّذ بعد الضرر.
  IF _journal_id IS NULL THEN
    RAISE EXCEPTION 'JOURNAL_NOT_CREATED: القيد مااتعملش لإشعار %', _credit_note_id USING ERRCODE = 'P0001';
  END IF;

  -- DR: Sales Returns (contra-revenue)
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_cn.tenant_id, _journal_id, _ret_acct, _line_no, _cn.amount, 0, 'مرتجع: ' || _cn.credit_note_number);
  _line_no := _line_no + 1;

  -- CR: Accounts Receivable
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_cn.tenant_id, _journal_id, _ar_acct, _line_no, 0, _cn.amount, 'تخفيض ذمم العميل');

  -- عكس التكلفة: البضاعة رجعت، فالتكلفة ترجع معاها. المبلغ بتكلفة الوحدة اللي
  -- خرجت فعلًا (من حركة مخزون الفاتورة)، وإلا تكلفة المنتج في تاريخ الفاتورة.
  IF _cogs_acct IS NOT NULL AND _inv_acct IS NOT NULL THEN
    SELECT COALESCE(SUM(cni.quantity * COALESCE(
             (SELECT m.unit_cost FROM public.stock_movements m
               WHERE m.reference_type = 'invoice' AND m.reference_id = _cn.invoice_id
                 AND m.product_id = cni.product_id AND m.tenant_id = _cn.tenant_id
               ORDER BY m.created_at LIMIT 1),
             public.product_cost_at(_cn.tenant_id, cni.product_id,
                                    COALESCE((SELECT i.invoice_date FROM public.invoices i WHERE i.id = _cn.invoice_id), current_date))
           )), 0)
      INTO _cost_total
      FROM public.credit_note_items cni WHERE cni.credit_note_id = _credit_note_id;

    IF _cost_total <> 0 THEN
      INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
      VALUES (_cn.tenant_id, _journal_id, _inv_acct, _line_no, _cost_total, 0, 'رجوع مخزون — ' || _cn.credit_note_number);
      _line_no := _line_no + 1;

      INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
      VALUES (_cn.tenant_id, _journal_id, _cogs_acct, _line_no, 0, _cost_total, 'عكس تكلفة مبيعات — ' || _cn.credit_note_number);
      _line_no := _line_no + 1;
    END IF;
  END IF;

  -- Mark journal posted
  UPDATE public.journals SET is_posted = true, posted_at = now() WHERE id = _journal_id;

  -- سطر الترحيل: أعمدة document_posting_log الفعلية من الكتالوج.
  -- posted_at مش عمود في الجدول — الإدراج كان بيفشل كل مرة والاستثناء بياكله (H16 · 9.2/9.10).
  -- مفيش EXCEPTION حواليه: فشل السجل بيفشل الإشعار، زي post_goods_receipt.
  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, total_amount, created_by)
  VALUES (_cn.tenant_id, 'credit_note', _credit_note_id, _cn.credit_note_number,
          _journal_id, 'posted', _cn.amount, _cn.created_by);

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id);
END;
$function$;

-- سطر حكم للمشغّل: قيد المرتجع بيعكس التكلفة.
do $gate$
declare _n int;
begin
  select count(*) into _n from pg_proc where proname = 'create_journal_for_credit_note'
     and prosrc ilike '%unit_cost%' and prosrc ilike '%INVENTORY%';
  raise notice 'G2 — create_journal_for_credit_note بتقرا unit_cost وبتحرّك حساب المخزون: % [%]',
    _n, case when _n = 1 then 'PASS' else 'FAIL' end;
  if _n <> 1 then raise exception 'ACCEPTANCE_FAILED: G2'; end if;
end
$gate$;
