-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 4d99c919ede7b5b87683af7cbc86f6fc6bba2d85ca0b634b7225de8cd9b2d3a2

CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_rows int := 0;
  v_cc uuid; v_pr uuid; v_dp uuid;
  v_doc_table text; v_doc_tenant uuid; v_doc_rows int;
  v_constraint text;
BEGIN
  PERFORM set_config('app.writer', 'post_document_atomic', true);
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  IF p_source_type IS NULL OR p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_INVALID: مصدر المستند ناقص (type=%, id=%)', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  END IF;

  -- GAP 3 (company match): the document itself must belong to the company being posted into.
  -- p_context->>'tenant_id' is caller-supplied, so it proves nothing about the document.
  -- H07-A / N11: كل نوع مستند ليه جدول معروف. اللي مش هنا بيترفض SOURCE_UNMAPPED
  -- بدل ما يترحّل بلا تحقق شركة. الأنواع اللي كانت ناقصة هي اللي المسار القديم بيكتبها
  -- من غير المرور بالعقد ده.
  v_doc_table := CASE p_source_type
                   WHEN 'invoice' THEN 'invoices'
                   WHEN 'expense' THEN 'expenses'
                   WHEN 'payment' THEN 'payments'
                   WHEN 'delivery_note' THEN 'delivery_notes'
                   WHEN 'goods_receipt' THEN 'goods_receipts'
                   WHEN 'purchase_invoice' THEN 'purchase_invoices'
                   WHEN 'credit_note' THEN 'credit_notes'
                   WHEN 'credit_note_inventory' THEN 'credit_notes'
                   WHEN 'supplier_payment' THEN 'supplier_payments'
                   WHEN 'invoice_void' THEN 'invoices'
                 END;
  IF v_doc_table IS NULL THEN
    RAISE EXCEPTION 'SOURCE_UNMAPPED: نوع المستند % مالوش جدول معروف — الترحيل مرفوض بدل ما يترحّل بلا تحقق شركة', p_source_type
      USING ERRCODE = 'check_violation';
  END IF;
  -- ثلاث حالات مختلفة، وكل واحدة ليها رسالة وERRCODE مختلف:
  --   (أ) مفيش صف خالص            → SOURCE_NOT_FOUND
  --   (ب) صف موجود وtenant_id NULL → SOURCE_TENANT_NULL (مستند بلا شركة — عيب بيانات،
  --       مش مستند مش موجود، ومينفعش يترحّل في شركة عشوائية)
  --   (ج) صف موجود لشركة تانية     → TENANT_MISMATCH
  EXECUTE format('SELECT tenant_id FROM public.%I WHERE id = $1', v_doc_table)
     INTO v_doc_tenant USING p_source_id;
  GET DIAGNOSTICS v_doc_rows = ROW_COUNT;   -- أدق من FOUND مع EXECUTE
  IF v_doc_rows = 0 THEN
    RAISE EXCEPTION 'SOURCE_NOT_FOUND: المستند % (%) مش موجود', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS NULL THEN
    RAISE EXCEPTION 'SOURCE_TENANT_NULL: المستند % (%) موجود بلا شركة (tenant_id = NULL) — حالة مش واردة على المخطط الحالي (tenant_id NOT NULL في invoices/expenses/payments)؛ بتظهر بس لو القيد اتشال', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: المستند بتاع شركة تانية (%) — الترحيل في الشركة % مرفوض', v_doc_tenant, v_tenant
      USING ERRCODE = '42501';
  END IF;

  -- GAP 2 (idempotency): serialise concurrent postings of the same document, so two sessions
  -- cannot both pass the pre-check below. Released automatically at commit/rollback.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_tenant::text || '|' || p_source_type || '|' || p_source_id::text, 0));

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  -- H07-A / 9.4: مستندات اترحّلت من المسار القديم قبل ما سجل الترحيل يبقى إلزامي مالهاش
  -- صف في document_posting_log (قياس 2026-12-28: 85 دفعة + 21 إشعار دائن + 24 فاتورة
  -- مشتريات). البحث في السجل لوحده كان بيسمح بترحيل تاني لنفس المستند.
  -- القيد المرحّل نفسه هو الدليل: لو موجود، ده هو الترحيل، ونرجّعه بدل ما نعمل قيد تاني.
  -- قيدين مستثنيين: العكسي (reverses_journal_id) لأنه مش ترحيل للمستند، والأصل اللي
  -- اتعمل له قيد عكسي (مستند ملغي) — ده لازم يترحّل من جديد لو رجع للاعتماد، مش يرجّع
  -- القيد الملغي.
  SELECT j.id INTO v_existing
    FROM public.journals j
   WHERE j.tenant_id = v_tenant
     AND j.source_type = p_source_type
     AND j.source_id = p_source_id
     AND j.is_posted
     AND j.reverses_journal_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM public.journals r WHERE r.reverses_journal_id = j.id)
   ORDER BY j.created_at, j.id
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open' AND is_closed IS NOT TRUE   -- الشرطين مع بعض: status وis_closed (فيه trigger بيزامنهم)
   ORDER BY start_date DESC LIMIT 1
     FOR SHARE;   -- GAP 1: hold the period row until commit, so a concurrent close waits for us
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      IF v_line->>'amount' IS NULL THEN
        RAISE EXCEPTION 'AMOUNT_MISSING: سطر من غير مبلغ — لا يُرحَّل مستند بسطر ناقص'
          USING ERRCODE = 'check_violation';
      END IF;
      v_amount := round((v_line->>'amount')::numeric, 2);
      IF v_amount < 0 THEN
        RAISE EXCEPTION 'AMOUNT_NEGATIVE: سطر بمبلغ سالب (%) — لا يُرحَّل مستند بمبلغ سالب', v_amount
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_amount = 0 THEN CONTINUE; END IF;

      v_side := lower(v_line->>'side');
      IF v_side IS NULL OR v_side NOT IN ('debit','credit') THEN
        RAISE EXCEPTION 'SIDE_INVALID: سطر بجهة غير debit/credit (%) — لا يُرحَّل مستند بجهة غير معروفة', COALESCE(v_side,'NULL')
          USING ERRCODE = 'check_violation';
      END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );
      v_rows := v_rows + 1;

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF v_rows = 0 THEN
      RAISE EXCEPTION 'EMPTY_JOURNAL: قيد بلا سطور — لا يُرحَّل مستند بلا مبلغ'
        USING ERRCODE = 'check_violation';
    END IF;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    -- H07-B1: رقم المستند في السجل. العقد بياخده من السياق لما المتصل يبعته،
    -- ولو مش مبعوت يفضل NULL زي كل النداءات الحالية (مفيش تغيير سلوك لأي مسار تاني).
    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, NULLIF(p_context->>'document_number',''), v_journal_id,
      'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION
    WHEN unique_violation THEN
      -- GAP 2 belt and braces: if the log row was inserted by another session between our
      -- pre-check and our insert, this block is rolled back with our journal and we return
      -- the journal that won, instead of failing the caller.
      -- مقصورة على الفهرس المتوقع uq_dpl_source_event: أي تعارض تاني (زي journal_number)
      -- بيتصعّد زي ما هو، مش بيتحول لنجاح.
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint IS DISTINCT FROM 'uq_dpl_source_event' THEN RAISE; END IF;
      SELECT journal_id INTO v_existing
        FROM public.document_posting_log
       WHERE tenant_id = v_tenant AND document_type = p_source_type
         AND document_id = p_source_id
         AND COALESCE(reason,'') = COALESCE(p_event,'')
         AND status = 'posted'
       LIMIT 1;
      IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;
      RAISE;
    WHEN OTHERS THEN
      PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
      RAISE;
  END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _total numeric(18,2);
  _journal_id uuid;
BEGIN
  -- H07-B1: نفس الحراس اللي كانت هنا بالحرف (هوية، صلاحية، حالة، بنود، تكلفة صفر).
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN RETURN jsonb_build_object('success', false, 'error', 'no_items'); END IF;

  -- تكلفة صفر = تعليق، مش ترحيل. نفس الرسالة والتفصيل اللي كانوا في create_journal_for_goods_receipt.
  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
    INTO _total FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'receipt_id', p_id,
        'total', _total,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد — مش إن الصفر غلط',
        'gap', 'نفس فجوة التسليم: goods_receipt_items.unit_cost مالوش حقل توثيق بيفرّق «مش محدد» عن «صفر موثق».',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي — أيهم أول',
        'hint', 'حدّد unit_cost في بنود الاستلام قبل الترحيل.'));
  END IF;

  -- الحالة والقيد في معاملة واحدة، وبلا catch بيبلع: أي فشل بيرفع ويرجّع الحالة زي ما كانت.
  UPDATE public.goods_receipts
     SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
   WHERE id = p_id;

  _journal_id := public.post_document_atomic(
    'goods_receipt.posted',
    'goods_receipt',
    p_id,
    jsonb_build_object(
      'tenant_id', _row.tenant_id,
      'document_number', _row.receipt_number,
      'journal_date', _row.received_date,
      'description', 'استلام بضاعة: ' || _row.receipt_number,
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', 'INVENTORY', 'side', 'debit',  'amount', _total, 'memo', 'Inventory in — ' || _row.receipt_number),
        jsonb_build_object('account_code', 'GR_IR',     'side', 'credit', 'amount', _total, 'memo', 'GR/IR clearing — ' || _row.receipt_number)
      )
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'receipt_id', p_id,
    'items_processed', _items_count,
    'journal', jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total)
  );
END $function$;
