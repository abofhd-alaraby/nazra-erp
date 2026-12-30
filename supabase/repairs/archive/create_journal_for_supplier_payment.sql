CREATE OR REPLACE FUNCTION public.create_journal_for_supplier_payment(_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _pay RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ap_acct uuid;
  _cash_acct uuid;
  _line_no int := 1;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals
             WHERE source_type = 'supplier_payment' AND source_id = _payment_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, supplier_id, amount, payment_method, payment_date, reference_number, created_by
  INTO _pay FROM public.supplier_payments WHERE id = _payment_id;

  IF _pay.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'payment_not_found');
  END IF;
  IF COALESCE(_pay.amount, 0) <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_amount');
  END IF;

  SELECT id INTO _period_id FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _pay.tenant_id AND is_closed = false
    AND _pay.payment_date BETWEEN start_date AND end_date LIMIT 1;
  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _pay.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ap_acct := public.resolve_posting_account(_pay.tenant_id, 'AP');
  _cash_acct := public.resolve_posting_account(_pay.tenant_id,
    CASE WHEN _pay.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END);

  IF _ap_acct IS NULL OR _cash_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('AP', _ap_acct, 'CASH_BANK', _cash_acct));
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted)
  VALUES (_pay.tenant_id, _period_id, _pay.payment_date,
          'دفعة مورد' || COALESCE(' — ' || _pay.reference_number, ''),
          'supplier_payment', _payment_id, _pay.created_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_pay.tenant_id, _journal_id, _ap_acct, _line_no, _pay.amount, 0, 'سداد ذمم مورد');
  _line_no := _line_no + 1;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_pay.tenant_id, _journal_id, _cash_acct, _line_no, 0, _pay.amount,
          CASE WHEN _pay.payment_method = 'cash' THEN 'نقدية' ELSE 'بنك' END);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _pay.amount);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;
