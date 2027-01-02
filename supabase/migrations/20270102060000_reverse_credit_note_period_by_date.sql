-- 20270102060000 · عكس قيد إشعار دائن: الفترة بتتختار بالتاريخ مش بالأحدث
--
-- العيب (مقاس على بناء من 83a668ff): الدالة بتختار الفترة بـ
--   ORDER BY end_date DESC LIMIT 1
-- بلا أي مطابقة لتاريخ القيد، وتكتب القيد بتاريخ CURRENT_DATE. فأي مستأجر عنده
-- أكتر من فترة مفتوحة (مثلًا 2027 و2028) بيدفع عكس قيد 2027 على فترة 2028،
-- وتريجر trg_enforce_fiscal_period_open بيرفض:
--   تاريخ القيد (2027-01-01) خارج نطاق الفترة المالية المختارة (2028-01-01—2028-12-31)
-- والنتيجة إن cancel_credit_note بترجّع CANCEL_FAILED — يعني إلغاء الإشعار
-- مستحيل في أي شركة بفترتين مفتوحتين.
--
-- الإصلاح: مطابقة التاريخ أولًا (النهاردة)، ثم تاريخ القيد الأصلي كـfallback،
-- وتاريخ القيد بيتقيّد جوه الفترة المختارة. نفس ترتيب create_journal_for_credit_note.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

CREATE OR REPLACE FUNCTION public.reverse_journal_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _orig RECORD;
  _new_journal uuid;
  _entry RECORD;
  _line int := 1;
  _period_id uuid;
  _p_start date;
  _p_end date;
  _new_date date;
BEGIN
  SELECT * INTO _orig FROM public.journals
  WHERE source_type = 'credit_note' AND source_id = _credit_note_id
  ORDER BY created_at DESC LIMIT 1;

  IF _orig.id IS NULL THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'no_journal_to_reverse');
  END IF;

  -- الفترة بتتختار بالتاريخ، مش بالأحدث: قيد العكس بيخص حركة حصلت في تاريخ
  -- معيّن، وفترة تانية مفتوحة بعدها مش مكانه. الأول الفترة اللي فيها النهاردة،
  -- وبعدين اللي فيها تاريخ القيد الأصلي، وبعدين نرفض.
  SELECT id, start_date, end_date INTO _period_id, _p_start, _p_end
  FROM public.fiscal_periods
  WHERE tenant_id = _orig.tenant_id AND is_closed = false
    AND CURRENT_DATE BETWEEN start_date AND end_date
  ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id, start_date, end_date INTO _period_id, _p_start, _p_end
    FROM public.fiscal_periods
    WHERE tenant_id = _orig.tenant_id AND is_closed = false
      AND _orig.journal_date BETWEEN start_date AND end_date
    ORDER BY start_date DESC LIMIT 1;
  END IF;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  -- تاريخ القيد لازم يقع جوه الفترة المختارة، وإلا حارس الفترة بيرفض الإدخال.
  _new_date := GREATEST(_p_start, LEAST(COALESCE(_orig.journal_date, CURRENT_DATE), _p_end));

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted, posted_at)
  VALUES (_orig.tenant_id, _period_id, _new_date,
          'عكس قيد مرتجع ملغي: ' || COALESCE(_orig.description, ''),
          'credit_note_reversal', _credit_note_id, auth.uid(), true, now())
  RETURNING id INTO _new_journal;

  FOR _entry IN
    SELECT account_id, debit_amount, credit_amount, memo
    FROM public.journal_entries WHERE journal_id = _orig.id ORDER BY line_number
  LOOP
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_orig.tenant_id, _new_journal, _entry.account_id, _line,
            _entry.credit_amount, _entry.debit_amount,
            'عكس: ' || COALESCE(_entry.memo, ''));
    _line := _line + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'reversal_journal_id', _new_journal);
END;
$function$
