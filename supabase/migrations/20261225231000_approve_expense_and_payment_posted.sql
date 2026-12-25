-- 20261225231000_approve_expense_and_payment_posted.sql
--
-- الغرض: اعتماد المصروف وتسجيل الدفعة بقوا ذرّيين زي الفاتورة — الحالة + القيد في معاملة
-- واحدة، ومفيش اعتماد/تسجيل من غير قيد، وفشل الترحيل بيرجع خطأ صريح للمستدعي.
--
-- المشكلة اللي بيقفلها: approve-expense/index.ts وprocess-payment/index.ts كانوا بيمسكوا
-- فشل الترحيل في catch وبيسجلوه "non-fatal" ويكمّلوا — يعني مصروف معتمد بلا قيد ودفعة
-- مسجلة بلا قيد، والتطبيق بيرجع نجاح.
--
-- الشكل متطابق مع approve_invoice_posted (قرار ٨ ديسمبر للفاتورة، وتوسيعه للمصروف والدفعة
-- نفس القاعدة): قفل الصف (FOR UPDATE) → هوية مستخدم مطلوبة → فحص المستأجر → الصلاحية →
-- فحص الحالة → تحديث الحالة → post_document_atomic في نفس المعاملة → إرجاع رقم القيد.
--
-- ملاحظة على السطور المحاسبية: بتستخدم مفاتيح posting_account_map زي الفاتورة:
--   مصروف:  مدين EXPENSE_DEFAULT  / دائن CASH أو BANK حسب طريقة الدفع
--   دفعة:   مدين CASH أو BANK      / دائن AR
-- (المفاتيح دي موجودة في posting_account_map لكل شركة؛ لو مفتاح ناقص، post_document_atomic
-- بترفض برسالة «لم يتم العثور على الحساب» — رفض صريح، مش نجاح صامت.)
--
-- الصلاحيات (v8): اعتماد المصروف = admin أو accountant أو مفتاح expenses.approve — نفس شرط
-- الـEdge بالحرف (approve-expense بيفحص has_role admin/accountant)، والمفتاح بيوسّع مش بيستبدل.
-- تسجيل الدفعة = check_section_permission(auth.uid(),'payments','create') — نفس اللي الـEdge
-- بيستخدمه، ومفيش مفتاح payments.record في الكتالوج أصلًا.
--
-- منع اعتماد الشخص لمصروفه: SELF_APPROVAL لو auth.uid() = expenses.created_by (نفس شرط
-- trg_guard_invoice_self_approval على الفواتير).
--
-- المنح (v8): authenticated بس. اتشال service_role لأن المسار كله بيشترط هوية مستخدم
-- (SERVICE_ROLE_ONLY)، ومنحه كان سطح زيادة بلا استخدام.

BEGIN;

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

  SELECT e.id, e.tenant_id, e.expense_number, e.amount, e.status, e.payment_method, e.created_by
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

  SELECT p.id, p.tenant_id, p.payment_number, p.amount, p.payment_method, p.invoice_id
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

REVOKE ALL ON FUNCTION public.approve_expense_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.approve_expense_posted(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.record_payment_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_payment_posted(uuid) TO authenticated;

COMMIT;
