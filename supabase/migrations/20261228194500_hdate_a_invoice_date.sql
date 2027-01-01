-- NOTES (recorded 2026-12-28, after execution on production):
-- 1. After this package, posting CAN fail when a document date falls outside an open fiscal
--    period. Before it, that failure was impossible. Anyone closing a period must know that
--    closing it now blocks posting documents dated inside it.
-- 2. DEFAULT CURRENT_DATE is a bridge, not a fix: the invoice screen does not send invoice_date
--    yet, so an invoice recorded with an older document date gets today's date.
-- 3. Rollback drops the column and loses every invoice_date recorded after this package ran.
-- (أ) العمود + المسار الجديد — آمن: مفيش تغيير في أي قيد قائم
alter table public.invoices add column if not exists invoice_date date;

update public.invoices set invoice_date = created_at::date where invoice_date is null;

alter table public.invoices alter column invoice_date set not null;
alter table public.invoices alter column invoice_date set default current_date;

comment on column public.invoices.invoice_date is
  'تاريخ المستند — أساس تاريخ القيد. قبل إضافته كان post_document_atomic بياخد CURRENT_DATE فكوّم إيراد ست شهور في 2026-12-26.';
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
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;
CREATE OR REPLACE FUNCTION public.approve_expense_posted(p_expense_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_exp record;
  v_journal uuid;
  v_credit_key text;
BEGIN
  PERFORM set_config('app.writer', 'approve_expense_posted', true);

  SELECT e.id, e.tenant_id, e.expense_number, e.amount, e.status, e.payment_method, e.created_by, e.expense_date
    INTO v_exp
    FROM public.expenses e WHERE e.id = p_expense_id
    FOR UPDATE;

  IF v_exp.id IS NULL THEN
    RAISE EXCEPTION 'EXPENSE_NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_expense_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود في مستأجرك';
  END IF;
  -- نفس شرط الـEdge: admin أو accountant أو مفتاح expenses.approve (توسيع مش استبدال)
  IF NOT (
       public.has_role(auth.uid(), 'admin'::public.app_role)
    OR public.has_role(auth.uid(), 'accountant'::public.app_role)
    OR public.check_permission_item('expenses.approve')
  ) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف يحتاج صلاحية «اعتماد المصروفات»'
      USING ERRCODE = '42501';
  END IF;

  -- مفيش اعتماد ذاتي: اللي أنشأ المصروف مايعتمدوش
  IF v_exp.created_by IS NOT NULL AND v_exp.created_by = auth.uid() THEN
    RAISE EXCEPTION 'SELF_APPROVAL: مينفعش تعتمد مصروف أنت اللي أنشأته — اعتماده لازم يكون من حد تاني'
      USING ERRCODE = '42501';
  END IF;

  IF v_exp.status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: المصروف معتمد بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد مصروف في حالة % — المسموح pending فقط', coalesce(v_exp.status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('expense', p_expense_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للمصروف قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.expenses
     SET status = 'approved',
         approved_by = auth.uid()
   WHERE id = p_expense_id;

  v_credit_key := CASE WHEN v_exp.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    'expense.approved',
    'expense',
    p_expense_id,
    jsonb_build_object(
      'tenant_id', v_exp.tenant_id,
      -- تاريخ المصروف مش تاريخ الاعتماد
      'journal_date', v_exp.expense_date,
      'description', 'مصروف رقم ' || COALESCE(v_exp.expense_number, p_expense_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', 'EXPENSE_DEFAULT', 'side', 'debit',  'amount', COALESCE(v_exp.amount,0), 'memo', 'مصروف — ' || COALESCE(v_exp.expense_number,'')),
        jsonb_build_object('account_code', v_credit_key,     'side', 'credit', 'amount', COALESCE(v_exp.amount,0), 'memo', 'دفع مصروف — ' || COALESCE(v_exp.expense_number,''))
      )
    )
  );

  RETURN v_journal;
END;
$function$;
CREATE OR REPLACE FUNCTION public.record_payment_posted(p_payment_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_pay record;
  v_journal uuid;
  v_debit_key text;
BEGIN
  PERFORM set_config('app.writer', 'record_payment_posted', true);

  SELECT p.id, p.tenant_id, p.payment_number, p.amount, p.payment_method, p.invoice_id, p.payment_date
    INTO v_pay
    FROM public.payments p WHERE p.id = p_payment_id
    FOR UPDATE;

  IF v_pay.id IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_NOT_FOUND: الدفعة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: record_payment_posted تحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_pay.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الدفعة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  IF v_pay.amount IS NULL OR v_pay.amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('payment', p_payment_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للدفعة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  v_debit_key := CASE WHEN v_pay.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    CASE WHEN v_pay.payment_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    p_payment_id,
    jsonb_build_object(
      'tenant_id', v_pay.tenant_id,
      -- تاريخ الدفعة مش تاريخ التسجيل
      'journal_date', v_pay.payment_date,
      'description', 'سداد رقم ' || COALESCE(v_pay.payment_number, p_payment_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', COALESCE(v_pay.amount,0), 'memo', 'تحصيل — ' || COALESCE(v_pay.payment_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', COALESCE(v_pay.amount,0), 'memo', 'ذمم العملاء — ' || COALESCE(v_pay.payment_number,''))
      )
    )
  );

  RETURN v_journal;
END;
$function$;
