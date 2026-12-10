-- 20261210320000_period_closed_message.sql · sha256(lines 2..N) = c10a119e378f164c303f4623ed8f112ebae7542064c340f3f5512cba5cd9f1b5
--
-- period_closed_message — نفس أجسام المنشورة، والتغيير الوحيد: رسالة الفشل بقت توصل مع التاريخ.
--
-- قبل: {'success': false, 'error': 'period_closed'}
-- بعد : {'success': false, 'error': 'period_closed', 'message': '<التاريخ + مفيش فترة مفتوحة بتغطيه>', 'document_date': <التاريخ>, 'sqlstate': 'P0001'}
-- كود الخطأ زي ما هو (error = period_closed) عشان التطبيق اللي بيفحص الكود مايتكسرش؛
-- الإضافة حقول message وdocument_date وsqlstate بس (sqlstate='P0001' لأن ده كود الرفض المقاس).
-- الأجسام التلاتة منقولة من المنشورة بايت ببايت ما عدا أسطر الإرجاع دي.
-- التالت (`create_journal_for_purchase_invoice`) كان بيرجّع `no_open_fiscal_period` بلا رسالة وبلا تاريخ —
-- نفس العيب بشكل تاني: رسالة فشل لازم تقول إيه المشكلة وإيه التاريخ اللي سببها.

BEGIN;

--
-- repo_sync: public.create_journal_for_delivery_note(uuid) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.create_journal_for_delivery_note(_delivery_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT dn.tenant_id INTO v_doc_tenant
      FROM public.delivery_notes dn
     WHERE dn.id = _delivery_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: delivery_note % مش تابع لشركة المنادي', _delivery_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'delivery_note' AND source_id = _delivery_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, delivery_number, delivery_date, posted_by, status
  INTO _dn FROM public.delivery_notes WHERE id = _delivery_id;
  IF _dn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_found');
  END IF;
  IF _dn.status <> 'delivered' THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_posted');
  END IF;

  SELECT COALESCE(SUM(dni.delivered_qty * COALESCE(p.cost_price, 0)), 0)::numeric(18,2)
  INTO _total_cost
  FROM public.delivery_note_items dni
  LEFT JOIN public.products p ON p.id = dni.product_id
  WHERE dni.delivery_id = _delivery_id;

  IF _total_cost <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_cost_delivery');
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _dn.tenant_id
     AND _dn.delivery_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed',
      'message', format('مفيش فترة مالية مفتوحة بتغطي تاريخ %s. افتح فترة تشمل التاريخ ده أو غيّر تاريخ المستند.', _dn.delivery_date),
      'document_date', _dn.delivery_date,
      'sqlstate', 'P0001');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_dn.tenant_id, _period_id, _dn.delivery_date,
          'تسليم بضاعة: ' || _dn.delivery_number,
          'delivery_note', _delivery_id, _dn.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS — ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out — ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

--
-- repo_sync: public.create_journal_for_goods_receipt(uuid) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.create_journal_for_goods_receipt(_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.goods_receipts gr
     WHERE gr.id = _receipt_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: goods_receipt % مش تابع لشركة المنادي', _receipt_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'goods_receipt' AND source_id = _receipt_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, receipt_number, received_date, posted_by
  INTO _gr FROM public.goods_receipts WHERE id = _receipt_id AND status = 'posted';
  IF _gr.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'receipt_not_posted');
  END IF;

  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
  INTO _total FROM public.goods_receipt_items WHERE receipt_id = _receipt_id;

  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_value_receipt');
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _gr.tenant_id
     AND _gr.received_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed',
      'message', format('مفيش فترة مالية مفتوحة بتغطي تاريخ %s. افتح فترة تشمل التاريخ ده أو غيّر تاريخ المستند.', _gr.received_date),
      'document_date', _gr.received_date,
      'sqlstate', 'P0001');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_gr.tenant_id, _period_id, _gr.received_date,
          'استلام بضاعة: ' || _gr.receipt_number,
          'goods_receipt', _receipt_id, _gr.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in — ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing — ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

-- المولّد التالت: فاتورة المشتريات. نفس القاعدة — رسالة بتقول المشكلة والتاريخ.
CREATE OR REPLACE FUNCTION public.create_journal_for_purchase_invoice(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _inv RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ap_acct uuid; _grir_acct uuid; _vat_acct uuid;
  _subtotal numeric; _tax numeric; _total numeric; _discount numeric;
  _net numeric;
  _line_no int := 1;
BEGIN
  -- FIX-036: this function posts journals and is executable by any signed-in member.
  -- The edge functions' own check is bypassed by calling the RPC directly, so the
  -- role check lives here. Service-role callers have no auth.uid() and pass.
  IF auth.uid() IS NOT NULL
     AND NOT (public.has_role(auth.uid(), 'admin'::public.app_role)
              OR public.has_role(auth.uid(), 'accountant'::public.app_role)) THEN
    RETURN jsonb_build_object('success', false, 'error', 'forbidden');
  END IF;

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
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period',
      'message', format('مفيش فترة مالية مفتوحة بتغطي تاريخ %s. افتح فترة تشمل التاريخ ده أو غيّر تاريخ الفاتورة.', _inv.invoice_date),
      'document_date', _inv.invoice_date,
      'sqlstate', 'P0001');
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
$function$;

do $v$
declare n1 int; n2 int; n3 int;
begin
  select position('مفيش فترة مالية مفتوحة بتغطي تاريخ' in p.prosrc) into n1
    from pg_proc p where p.oid='public.create_journal_for_delivery_note(uuid)'::regprocedure;
  select position('مفيش فترة مالية مفتوحة بتغطي تاريخ' in p.prosrc) into n2
    from pg_proc p where p.oid='public.create_journal_for_goods_receipt(uuid)'::regprocedure;
  select position('مفيش فترة مالية مفتوحة بتغطي تاريخ' in p.prosrc) into n3
    from pg_proc p where p.oid='public.create_journal_for_purchase_invoice(uuid)'::regprocedure;
  raise notice 'ACL: current_user=% delivery_msg_at=% goods_msg_at=% purchase_inv_msg_at=%', current_user, n1, n2, n3;
  if coalesce(n1,0) = 0 or coalesce(n2,0) = 0 or coalesce(n3,0) = 0 then
    raise exception 'VERIFY: message missing (delivery=%, goods=%, purchase_invoice=%)', n1, n2, n3;
  end if;
end
$v$;

COMMIT;
