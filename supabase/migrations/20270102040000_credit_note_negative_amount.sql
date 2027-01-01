-- 20270102040000 · إشعار دائن بمبلغ سالب: القيد بيتقلب بدل ما يتحوّل لمبلغ سالب
--
-- العيب: create_journal_for_credit_note بتحط _cn.amount في العمودين مباشرة
-- (مدين مرتجعات / دائن ذمم). لما الإشعار بمبلغ سالب، السطرين بيطلعوا بمبلغ
-- سالب، وvalid_entry_amounts بيرفضهم — فالإشعار بيتأكد وبيفضل بلا قيد،
-- وconfirm_credit_note بترجع success=true رغم إن الترحيل فشل.
--
-- الإصلاح: المبلغ في journal_entries يفضل موجب دايمًا. الإشعار السالب معناه
-- إن الأثر بالعكس، فالسطرين بيتقلبوا: دائن مرتجعات / مدين ذمم.
--
-- التعريف متسحب من المنشورة (pg_get_functiondef) واتغيّر فيه بلوك السطرين بس.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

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
  _ar_acct uuid; _ret_acct uuid;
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

   -- المبلغ الموجب: مرتجع بيقلل الإيراد والذمة (مدين مرتجعات / دائن ذمم).
   -- المبلغ السالب: إشعار بالعكس، يعني بيزوّد الذمة — نفس القيد بالجهة المعاكسة،
   -- والمبالغ في journal_entries تفضل موجبة دايمًا: قيد بمبلغ سالب مش قيد.
   IF COALESCE(_cn.amount, 0) >= 0 THEN
     INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
     VALUES (_cn.tenant_id, _journal_id, _ret_acct, _line_no, _cn.amount, 0, 'مرتجع: ' || _cn.credit_note_number);
     _line_no := _line_no + 1;

     INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
     VALUES (_cn.tenant_id, _journal_id, _ar_acct, _line_no, 0, _cn.amount, 'تخفيض ذمم العميل');
   ELSE
     INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
     VALUES (_cn.tenant_id, _journal_id, _ret_acct, _line_no, 0, -_cn.amount, 'عكس مرتجع (إشعار سالب): ' || _cn.credit_note_number);
     _line_no := _line_no + 1;

     INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
     VALUES (_cn.tenant_id, _journal_id, _ar_acct, _line_no, -_cn.amount, 0, 'زيادة ذمم العميل (إشعار سالب)');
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
$function$
