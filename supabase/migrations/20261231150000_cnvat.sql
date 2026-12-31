-- CNVAT-01 — عكس ضريبة القيمة المضافة في الإشعار الدائن.
--
-- المشكلة المقاسة: 21 قيد إشعار كلهم 1130ئ · 4100د، و2120 صفر سطر مدين في الدفتر كله.
-- يعني ضريبة المبيعات المرتجعة قاعدة كأنها مستحقة.
--
-- التغيير: سطر 2120 مدين بمبلغ الضريبة النسبية، وذمم العميل بتتخفض بالإجمالي شامل الضريبة.
-- القيد بيفضل متوازن: مدين = مبلغ + ضريبة · دائن = مبلغ + ضريبة.
--
-- ملاحظة ملكية: دالة ترحيل. الحزمة بتسلّمها كاملة، والتعديل محصور في تلات حتت ظاهرة.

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
  _ar_acct uuid; _ret_acct uuid; _vat_acct uuid;
  _vat numeric(15,2) := 0;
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

  -- ٨) التاريخ لازم يقع جوه الفترة المختارة. لو اخترنا فترة بديلة (تاريخ الإشعار بره
  -- كل الفترات المفتوحة)، القيد بيتاريخ بره فترته = قيد مرفوض محاسبيًا. بناخد آخر
  -- يوم في الفترة المفتوحة بدل ما نكتب بره.
  IF NOT EXISTS (SELECT 1 FROM public.fiscal_periods
                  WHERE id = _period_id AND _cn_date BETWEEN start_date AND end_date) THEN
    SELECT LEAST(GREATEST(_cn_date, start_date), end_date) INTO _cn_date
      FROM public.fiscal_periods WHERE id = _period_id;
    RAISE NOTICE 'CNVAT: تاريخ الإشعار الأصلي بره الفترة المفتوحة — القيد بتاريخ %', _cn_date;
  END IF;

  _ar_acct  := public.resolve_posting_account(_cn.tenant_id, 'AR');
  _ret_acct := public.resolve_posting_account(_cn.tenant_id, 'SALES_RETURNS');
  _vat_acct := public.resolve_posting_account(_cn.tenant_id, 'VAT_PAYABLE');

  IF _ar_acct IS NULL OR _ret_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
                              'detail', jsonb_build_object('AR', _ar_acct, 'SALES_RETURNS', _ret_acct));
  END IF;

  -- CNVAT-01: ضريبة الإشعار = نسبة ضريبة الفاتورة الأصلية مطبّقة على مبلغ الإشعار.
  -- credit_notes وcredit_note_items مالهومش عمود ضريبة، فالنسبة بتتحسب من الفاتورة.
  -- فاتورة بلا ضريبة (subtotal = 0 أو tax_amount = 0) ⇒ _vat = 0 والسطر بيتشال.
  SELECT round(c.amount * CASE WHEN i.subtotal > 0 THEN i.tax_amount / i.subtotal ELSE 0 END, 2)
    INTO _vat
    FROM public.credit_notes c
    JOIN public.invoices i ON i.id = c.invoice_id
   WHERE c.id = _credit_note_id;
  _vat := COALESCE(_vat, 0);
  IF _vat < 0 THEN _vat := 0; END IF;

  -- ٦) ضريبة غير صفرية ومفتاح VAT_PAYABLE ناقص ⇒ السطر كان بيتخطى والذمم بتتخفض
  -- بالضريبة، فالقيد بيطلع غير متوازن بمقدار الضريبة. دلوقتي بنرفض قبل أي كتابة.
  IF _vat > 0 AND _vat_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
                              'detail', jsonb_build_object('VAT_PAYABLE', null, 'required_vat', _vat),
                              'note', 'ضريبة الإشعار غير صفرية ومفتاح VAT_PAYABLE مش مربوط — القيد هيتطلع غير متوازن');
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

  -- DR: VAT Payable — عكس الضريبة المرتجعة (كانت بتفضل مستحقة على الحساب)
  IF _vat > 0 AND _vat_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_cn.tenant_id, _journal_id, _vat_acct, _line_no, _vat, 0, 'عكس ضريبة مرتجع: ' || _cn.credit_note_number);
    _line_no := _line_no + 1;
  END IF;

  -- CR: Accounts Receivable — الإجمالي شامل الضريبة، عشان القيد يفضل متوازن
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_cn.tenant_id, _journal_id, _ar_acct, _line_no, 0, _cn.amount + _vat, 'تخفيض ذمم العميل');

  -- ٦) تأكيد التوازن قبل الترحيل — قيد غير متوازن ما بيترحّلش.
  IF (SELECT COALESCE(SUM(debit_amount),0) - COALESCE(SUM(credit_amount),0)
        FROM public.journal_entries WHERE journal_id = _journal_id) <> 0 THEN
    RAISE EXCEPTION 'CNVAT_UNBALANCED: قيد الإشعار % غير متوازن — مدين % · دائن %',
      _credit_note_id,
      (SELECT COALESCE(SUM(debit_amount),0) FROM public.journal_entries WHERE journal_id = _journal_id),
      (SELECT COALESCE(SUM(credit_amount),0) FROM public.journal_entries WHERE journal_id = _journal_id)
      USING ERRCODE = 'P0001';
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
