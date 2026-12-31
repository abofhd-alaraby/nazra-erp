-- COGS-01 — approve_invoice_posted مع سطور تكلفة المبيعة.
--
-- التغيير: سطر واحد جوه بناء 'lines' — ضمّ سطور nz_invoice_cost_lines(_invoice_id) للقيد.
-- مفيش أي تغيير تاني: نفس الفحوص، نفس الحسابات، نفس journal_date = invoice_date، نفس post_document_atomic.
--
-- ملاحظة ملكية: الدالة دي دالة ترحيل. التعديل فيها لازم ينفذه اللي بيملك دوال الترحيل،
-- والحزمة دي بتسلّمه الدالة كاملة عشان ما يكتبش سطر بنفسه.

CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  PERFORM set_config('app.writer', 'approve_invoice_posted', true);

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status, i.invoice_date
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  -- مفيش اعتماد بلا فاعل: أي نداء بلا هوية مستخدم مرفوض، ومفيش فرع service_role بيعدّي.
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_invoice_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  -- فرق صريح بين «الجلسة بلا مستأجر افتراضي» و«الفاتورة مش في مستأجرك»: من غير الحارس ده
  -- الحالتين بيطلعوا NOT_FOUND، والمستخدم بيدوّر على فاتورة موجودة.
  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_permission_item('invoices.approve') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
      USING ERRCODE = '42501';
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.approval_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح pending فقط', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('invoice', _invoice_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للفاتورة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = auth.uid(),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  v_journal := public.post_document_atomic(
    'invoice.approved',
    'invoice',
    _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
      -- تاريخ المستند مش تاريخ الاعتماد: post_document_atomic بتاخد CURRENT_DATE
      -- لما journal_date متتبعتش، وده اللي كوّم إيراد ست شهور في 2026-12-26.
      'journal_date', v_inv.invoice_date,
      -- posting.ts مبيبعتش journal_date أصلًا، فـpost_document_atomic بياخد CURRENT_DATE.
      'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv.invoice_number, _invoice_id::text)
                     || ' - ' || COALESCE((SELECT c.name FROM public.customers c
                                              JOIN public.invoices i ON i.customer_id = c.id
                                             WHERE i.id = _invoice_id), 'عميل'),
      -- الحسابات بتتحل من posting_account_map بمفاتيح، زي save_invoice_with_items:
      -- AR → 1130 · REVENUE → 4100 · VAT_PAYABLE → 2120 · SALES_DISCOUNT → 4110 (القسم 6 من الملف ده بينقل المفتاح من 4100 إلى 4110).
      -- السطر الرابع شرط توازن مش تغيير سياسة: الخصم بيتخصم من total ومش من subtotal، فمن غيره
      -- القيد بيطلع غير متوازن (مدين 1050 / دائن 1150) وpost_document_atomic بترفضه.
      'lines', (
        SELECT jsonb_build_array(
                 jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),           'memo', 'ذمم العملاء — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal, 0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),             'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0),        'memo', 'خصم مسموح به — ' || i.invoice_number)
               )
               -- COGS-01: سطور تكلفة المبيعة (5100 مدين / 1140 دائن) بتتضاف للقيد نفسه.
               -- الدالة بترجع مصفوفة فاضية للخدمات وللأصناف بلا تكلفة، فالقيد بيفضل 3 سطور.
               || (public.nz_invoice_cost_lines(_invoice_id)->'lines')
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$


