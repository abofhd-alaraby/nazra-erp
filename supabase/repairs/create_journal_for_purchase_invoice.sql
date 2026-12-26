-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: بلا أثر على بناء نظيف
-- no effect - the posting keys and the function are already there
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
-- Purchase invoice -> GL journal
INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
SELECT a.tenant_id, 'GR_IR', a.id, 'حساب تسوية استلام البضاعة (GR/IR)'
FROM public.chart_of_accounts a
WHERE a.code = '1250'
  AND NOT EXISTS (SELECT 1 FROM public.posting_account_map m
                  WHERE m.tenant_id = a.tenant_id AND m.posting_key = 'GR_IR');

INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
SELECT a.tenant_id, 'VAT_RECEIVABLE', a.id, 'ضريبة المدخلات'
FROM public.chart_of_accounts a
WHERE a.code = '1290'
  AND NOT EXISTS (SELECT 1 FROM public.posting_account_map m
                  WHERE m.tenant_id = a.tenant_id AND m.posting_key = 'VAT_RECEIVABLE');

CREATE OR REPLACE FUNCTION public.create_journal_for_purchase_invoice(_invoice_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  _inv RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ap_acct uuid; _grir_acct uuid; _vat_acct uuid;
  _subtotal numeric; _tax numeric; _total numeric; _discount numeric;
  _net numeric;
  _line_no int := 1;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals
             WHERE source_type = 'purchase_invoice' AND source_id = _invoice_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, invoice_number, supplier_id, subtotal, tax_amount, total_amount,
         discount_amount, invoice_date, created_by, status
  INTO _inv FROM public.purchase_invoices WHERE id = _invoice_id;

  IF _inv.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_found');
  END IF;
  IF _inv.status <> 'posted' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_posted');
  END IF;

  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id
    AND is_closed = false
    AND _inv.invoice_date BETWEEN start_date AND end_date
  LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ap_acct    := public.resolve_posting_account(_inv.tenant_id, 'AP');
  _grir_acct  := public.resolve_posting_account(_inv.tenant_id, 'GR_IR');
  _vat_acct   := public.resolve_posting_account(_inv.tenant_id, 'VAT_RECEIVABLE');

  IF _ap_acct IS NULL OR _grir_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('AP', _ap_acct, 'GR_IR', _grir_acct, 'VAT_RECEIVABLE', _vat_acct));
  END IF;

  _subtotal := COALESCE(_inv.subtotal, 0);
  _tax      := COALESCE(_inv.tax_amount, 0);
  _total    := COALESCE(_inv.total_amount, 0);
  _discount := COALESCE(_inv.discount_amount, 0);
  _net      := _subtotal - _discount;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted)
  VALUES (_inv.tenant_id, _period_id, _inv.invoice_date,
          'فاتورة مشتريات مرحّلة: ' || _inv.invoice_number,
          'purchase_invoice', _invoice_id, _inv.created_by, false)
  RETURNING id INTO _journal_id;

  IF _net <> 0 THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _grir_acct, _line_no, _net, 0, 'GR/IR — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  IF _tax > 0 AND _vat_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _vat_acct, _line_no, _tax, 0, 'VAT input — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_inv.tenant_id, _journal_id, _ap_acct, _line_no, 0, _total, 'AP — ' || _inv.invoice_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END
$fn$;

GRANT EXECUTE ON FUNCTION public.create_journal_for_purchase_invoice(uuid) TO authenticated;
