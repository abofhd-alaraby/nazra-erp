-- 20270102164000 · إرجاع بوابتين اعتماد الفاتورة اللي اتشالوا في 20261228194500
--
-- **الكائنات اللي اتلمست:**
--   ١. `public.approve_invoice_posted(uuid)` — إعادة تعريف: الجسم الحالي + البوابتين.
--   ٢. قايمة الأعمدة في الـSELECT جوه الدالة — **زادت `i.total_amount`** (سطر مستقل،
--      من غيره البوابة بترمي `record "v_inv" is not assigned yet`).
--   ٣. `public.nz_approval_chain_satisfied(text, uuid)` — **إنشاء** (كانت ناقصة).
--   ٤. منح الدالة الجديدة — `revoke` من `public` و`anon` · `grant` لـ`service_role`.
--
-- **حد مفتوح، مش جزء من الترحيل ده:** الفرق في `journal_date` بين المستودع والمنشورة.
--
-- **الدالة `nz_approval_chain_satisfied` مش موجودة على قاعدة مشتقة من تصدير ٢٨ ديسمبر ١٢:١١،
-- والترحيل بينشئها بنص `20261228180000` سطر ٤٨٤–٤٩٦ حرفيًا.**
--
-- الحادثة: `20261228194500_hdate_a_invoice_date.sql` أعاد تعريف
-- `public.approve_invoice_posted` بنسخة **مش فيها** بوابة سلسلة الموافقات ولا بوابة
-- فصل المهام. التعريف اللي قبله (`20261228180000_h08_doc_guard.sql`) كان فيهم،
-- والتعريف المنشور على القاعدة فيهما برضه.
--
-- الترحيل ده بيرجّع البوابتين **بنصهم الحرفي** من `20261228180000` سطر ٥٥٠–٥٦٣،
-- وبيسيب باقي الجسم على نسخة `20261228194500` زي ما هي — بما فيها
-- `'journal_date', v_inv.invoice_date`. يعني مابيرجّعش الجسم القديم كله، بيرجّع
-- الفحصين اللي اتشالوا وبس.
--
-- **حد مفتوح (بند لوحده):** المنشورة مابتبعتش `journal_date`، فـ`post_document_atomic`
-- بتاخد `CURRENT_DATE` (سطر ١١٥ من `20261228140000_h07a_post_document_atomic_contract.sql`)
-- — يعني تاريخ الاعتماد مش تاريخ الفاتورة. نسخة المستودع بتبعت `invoice_date`.
-- **الفرق ده مش جزء من الترحيل ده ومتغيّرش فيه.**
--
-- **تعديل لازم في نفس الترحيل:** نسخة `20261228194500` بتقرا `invoice_date` بس،
-- وبوابة سلسلة الموافقات بتحتاج `v_inv.total_amount`. فالسطر بيضيف `i.total_amount`
-- للـSELECT — نفس اللي كان في `20261228180000` سطر ٥١٠. من غيره البوابة بترمي
-- `record "v_inv" is not assigned yet` بدل ما ترفض برسالتها.
--
-- مالمسش `trg_guard_invoice_self_approval` ولا `guard_invoice_self_approval()`.
--
-- **الـrollback بيرجّع النسخة اللي مفيهاش البوابتين — يعني بيعيد الحادثة. مايتاخدش غير بقرار.**

-- الاعتماد لازم دالة سلسلة الموافقات تكون موجودة. هي متعرّفة في
-- `20261228180000_h08_doc_guard.sql` سطر ٤٨٤ — لكن التصدير (٢٨ ديسمبر ١٢:١١) أقدم
-- من الملف (١٨:٠٠)، فالقاعدة المشتقة من التصدير مش شايلاها. الترحيل ده بينشئها
-- **بنصها الحرفي**، وبيقفل منحها زي باقي دوال المشروع.
CREATE OR REPLACE FUNCTION public.nz_approval_chain_satisfied(_entity_type text, _entity_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.approval_records r
     WHERE r.entity_type = _entity_type
       AND r.entity_id = _entity_id
       AND r.status = 'approved'
  );
$$;

revoke all on function public.nz_approval_chain_satisfied(text, uuid) from public;
revoke all on function public.nz_approval_chain_satisfied(text, uuid) from anon;
grant execute on function public.nz_approval_chain_satisfied(text, uuid) to service_role;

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

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status,
         i.invoice_date, i.total_amount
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

-- H08/2.5: سلسلة الموافقات — تُفعّل فقط لو فيه سلسلة مضبوطة للفاتورة بالمبلغ ده
  IF public.needs_approval('invoice', COALESCE(v_inv.total_amount, 0)) THEN
    IF NOT public.nz_approval_chain_satisfied('invoice', _invoice_id) THEN
      RAISE EXCEPTION 'APPROVAL_CHAIN_PENDING: سلسلة الموافقات لم تكتمل لهذه الفاتورة'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- H08/4.19: فصل المهام — تُفعّل فقط لو فيه قاعدة فعّالة في sod_rules
  IF (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'violated')::boolean THEN
    RAISE EXCEPTION 'SOD_VIOLATION: %',
      (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'message')
      USING ERRCODE = 'check_violation';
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
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;
