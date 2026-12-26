-- 20261226230000_post_document_atomic_gaps.sql | sha256(lines 2..N) = e338fd05a8ccd0d0e7a86a6a7c0bb90e2930922d4905980fd7402d4e412a69a0
-- الغرض: قفل ثلاث فجوات في post_document_atomic — من غير إعادة كتابة الدالة ومن غير لمس المنشورة.
-- كل الأرقام أدناه مقيسة على بناء محلي (PostgreSQL 16 + 281 ميجريشن من الريبو)، مش على المنشورة.
--
-- ٣ (الأخطر) مطابقة الشركة: الدالة كانت بتاخد tenant من p_context أو get_current_tenant()
--    ومابتتحققش إنه شركة المستند نفسه. القياس: فاتورة مبيعات تخص الشركة B، اترحلت بسياق
--    الشركة A من غير JWT (مسار service_role) ⇒ القيد اتكتب في دفاتر A (journal.tenant_id=A،
--    source_id=فاتورة B) من غير أي خطأ. ده مش تحقق ناقص، ده قيد في دفاتر الشركة الغلط.
--    بعد الحزمة: TENANT_MISMATCH (42501) ومفيش قيد.
--
-- ١ قفل الفترة: المشكلة مش فقدان قفل بس — قفل الفترة بيمرّ بـUPDATE على صف fiscal_periods،
--    والترحيل كان بيقرا الصف من غير قفل، فالـtrigger (enforce_fiscal_period_open) كمان
--    بيقرا النسخة القديمة (مفتوحة) لأن قفل الفترة لسه uncommitted ⇒ الاتنين بينجحوا.
--    القياس: معاملة بتقفل الفترة (uncommitted) + ترحيل في نفس اللحظة ⇒ القيد اتعمله كوميت
--    وفترة القيد status='closed' بعدها (2 معاملة نجحوا، مفيش ترتيب بينهم).
--    بعد الحزمة: SELECT ... FOR SHARE + إعادة فحص تحت القفل ⇒ الترحيل بيستنى القفل وبعدين
--    بيرفض «لا توجد فترة محاسبية مفتوحة»، صفر قيد.
--
-- ٢ منع التكرار: الفهرس الفريد uq_dpl_source_event **موجود** في بناء الريبو من الميجريشن
--    20260526081514، فالضرر الحقيقي مش قيد مكرر — الضرر كسر الـidempotency: ترحيلان متزامنان
--    لنفس (المستند، الحدث) بيعدّوا الفحص المسبق سوا، والتاني بيرجع خطأ 23505 duplicate key
--    بدل ما يرجّع نفس القيد. القياس قبل: قيد واحد + صف log واحد + خطأ 23505 للطلب التاني.
--    بعد: pg_advisory_xact_lock على (tenant|type|id|event) قبل الفحص ⇒ الاثنين بيرجّعوا نفس
--    الـjournal_id، قيد واحد، صف log واحد، صفر أخطاء.
--
-- الفرع: fix/post-document-atomic-gaps-v3 · الأساس: main 5405f147
-- الترقيم: 20261226230000 — من جرد أسماء ملفات supabase/migrations/ على كل فروق الريبو
-- (123 فرع، 363 بادئة، 368 ملف)؛ 20261226210000 محجوز لحزمة التقوية الأمنية v4،
-- و20261226220000 لحزمة الأقفال.
-- عدد الكائنات: دالة واحدة (CREATE OR REPLACE) + فهرس فريد واحد (لو ناقص).
-- هاش sha256 لكل كائن:
--   post_document_atomic                c6b1df9098a30e13bc632116c1af09c9025a52dbb8afd796773d9ecd1aec90d9
--   post_document_atomic (السابقة، للرجوع)  9fcb79a998985e3fe3206993d1f564a4e8238b4810837eb42ccbe88a181ac7ff
-- التحقق: supabase/verifications/20261226230000_post_document_atomic_gaps.verify.sql (قراءة فقط)
-- القياس: كله على بناء محلي. غير متحقق على الهدف.

BEGIN;

CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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
  v_doc_tenant uuid;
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

  -- القفل على (المستأجر، نوع المستند، معرّفه، الحدث) قبل أي قراءة أو كتابة.
  -- الفحص المسبق وحده مش كافٍ: طلبان متزامنان بيعدّوا الفحص سوا. القفل بيخلي التاني
  -- يستنى الأول، وبعد ما الأول يكمّل بيلاقي الصف في الفحص المسبق ويرجع نفس القيد.
  PERFORM pg_advisory_xact_lock(hashtextextended(
    v_tenant::text || '|' || p_source_type || '|' || p_source_id::text || '|' || COALESCE(p_event, ''), 0));

  -- شركة المستند نفسه، مش شركة السياق: p_context ممكن يجيب tenant غير شركة المستند.
  v_doc_tenant := CASE p_source_type
    WHEN 'invoice'          THEN (SELECT t.tenant_id FROM public.invoices t          WHERE t.id = p_source_id)
    WHEN 'payment'          THEN (SELECT t.tenant_id FROM public.payments t          WHERE t.id = p_source_id)
    WHEN 'expense'          THEN (SELECT t.tenant_id FROM public.expenses t          WHERE t.id = p_source_id)
    WHEN 'credit_note'      THEN (SELECT t.tenant_id FROM public.credit_notes t      WHERE t.id = p_source_id)
    WHEN 'goods_receipt'    THEN (SELECT t.tenant_id FROM public.goods_receipts t    WHERE t.id = p_source_id)
    WHEN 'delivery_note'    THEN (SELECT t.tenant_id FROM public.delivery_notes t    WHERE t.id = p_source_id)
    WHEN 'purchase_invoice' THEN (SELECT t.tenant_id FROM public.purchase_invoices t WHERE t.id = p_source_id)
    WHEN 'supplier_payment' THEN (SELECT t.tenant_id FROM public.supplier_payments t WHERE t.id = p_source_id)
    ELSE NULL
  END;
  IF v_doc_tenant IS NOT NULL AND v_doc_tenant IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: المستند % (%) يخص شركة مختلفة عن شركة الترحيل', p_source_type, p_source_id
      USING ERRCODE = '42501';
  END IF;

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  -- FOR SHARE على صف الفترة: قفل الفترة بيمرّ بـUPDATE على نفس الصف، فبيستنى لحد ما
  -- الترحيل يخلص. ولو القفل سبقنا واتعمل كوميت، إعادة قراءة الصف تحت القفل بترجّع
  -- الفترة مقفولة فمفيش صف مطابق — يعني إعادة فحص فعلية، مش قراءة من غير قفل.
  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1
   FOR SHARE;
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

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
    RAISE;
  END;
END;
$function$;

-- الفجوة ٢ (طبقة تانية): الفهرس الفريد على (المستأجر، النوع، المستند، الحدث) للصفوف
-- المرحّلة. موجود في بناء الريبو من الميجريشن 20260526081514، فالسكربت ده بيتأكد منه
-- وبيغطي قاعدة منشورة ناقصاها. لو فيه صفوف مكررة بيرفض برسالة واضحة بدل ما يفشل بـ23505.
DO $$
DECLARE
  v_dupes int;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_indexes
                  WHERE schemaname = 'public' AND indexname = 'uq_dpl_source_event') THEN
    SELECT count(*) INTO v_dupes FROM (
      SELECT 1 FROM public.document_posting_log
       WHERE status = 'posted'
       GROUP BY tenant_id, document_type, document_id, COALESCE(reason,'')
      HAVING count(*) > 1) d;
    IF v_dupes > 0 THEN
      RAISE EXCEPTION 'DUPLICATE_POSTED_ROWS: % مفتاح مكرر في document_posting_log — نظّفهم قبل إنشاء الفهرس', v_dupes;
    END IF;
    CREATE UNIQUE INDEX uq_dpl_source_event
      ON public.document_posting_log (tenant_id, document_type, document_id, COALESCE(reason,''))
      WHERE status = 'posted';
  END IF;
END $$;

COMMIT;
