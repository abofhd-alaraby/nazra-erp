-- 20261225233000_settle_invoices_atomic.rollback.sql
--
-- رجوع مكتفي بذاته لترحيل 20261225233000:
--   ١) بيمسح settle_invoices_atomic ومساعدها _payment_row_and_journal.
--   ٢) بيرجّع create_payment_posted لجسم 20261225232000 بالحرف (النسخة اللي كانت شغالة مع
--      الـEdge في v7) — لو ما رجّعتهاش، الدالة هتفضل بتنادي دالة ممسوحة وكل دفعة تفشل.
--   ٣) بيرجّع منح authenticated على post_document_atomic اللي الترحيل سحبه.
--
-- الـEdge: بعد الرجوع ده، الـEdge بتاع v7 (اللي بينادي create_payment_posted) بيفضل شغال
-- زي ما هو — مفيش RPC بيتشال من تحت الـEdge. اللي بيتشال بس هو settle_invoices_atomic،
-- فالواجهة الجديدة (MultiInvoiceSettlement بنداء settle) لازم ترجع للنسخة القديمة قبل الرجوع
-- أو في نفس النافذة، وإلا هتفشل بـfunction does not exist.
-- ملاحظة: تحديث invoices.paid_amount/payment_status اللي المساعد بقى بيعمله بيرجع شغل الـEdge
-- القديم (main) — يعني بعد الرجوع لازم الـEdge يرجع لنسخة main اللي بتحدّث الفاتورة، وإلا
-- الفواتير هتفضل pending بعد الدفع.
--
-- مفيش أي بيانات بتتمسح: الدفعات والقيود اللي اتسجلت بالتسوية بتفضل زي ما هي.

BEGIN;

REVOKE ALL ON FUNCTION public.settle_invoices_atomic(jsonb) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.settle_invoices_atomic(jsonb);

REVOKE ALL ON FUNCTION public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid);

REVOKE ALL ON FUNCTION public._assert_cash_register(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public._assert_cash_register(uuid,uuid);

-- رجوع قفل تعديل الدفعة المرحّلة لحالته قبل 233000 (بلا cash_register_id — زي الأصل)
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة. أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- حركة الخزنة للدفعة: التريجر والدالة الاتنين بيتمسحوا (الحركات المسجلة قبل الرجوع بتفضل
-- في cash_transactions — مفيش حذف بيانات).
DROP TRIGGER IF EXISTS trg_sync_payment_cash_movement ON public.payments;
REVOKE ALL ON FUNCTION public.sync_payment_cash_movement() FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.sync_payment_cash_movement();

DROP FUNCTION IF EXISTS public.create_payment_posted(jsonb);

CREATE OR REPLACE FUNCTION public.create_payment_posted(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_invoice record;
  v_payment_id uuid;
  v_journal uuid;
  v_amount numeric(15,2);
  v_method text;
  v_debit_key text;
  v_due numeric(15,2);
  v_payment_number text;
BEGIN
  PERFORM set_config('app.writer', 'create_payment_posted', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: create_payment_posted تحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  -- نفس سياسة الـEdge بالحرف: صلاحية قسم المدفوعات (create). مفيش مفتاح مخصص لتسجيل
  -- الدفعة في permission_catalog، والـEdge بيستخدم check_section_permission من الأصل.
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');

  SELECT i.id, i.tenant_id, i.invoice_number, i.status, i.approval_status, i.total_amount
    INTO v_invoice
    FROM public.invoices i
   WHERE i.id = NULLIF(p_payload->>'invoice_id','')::uuid
   FOR UPDATE;

  IF v_invoice.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;
  IF v_invoice.tenant_id IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF v_invoice.status = 'cancelled' THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية ولا يمكن السداد عليها' USING ERRCODE = 'check_violation';
  END IF;

  -- المتبقي على الفاتورة (نفس منطق الأرصدة: المدفوع من الدفعات، وإشعارات الدائن مستخرجة)
  SELECT COALESCE(v_invoice.total_amount,0) - COALESCE(SUM(p.amount),0)
    INTO v_due
    FROM public.payments p
   WHERE p.invoice_id = v_invoice.id;
  IF v_amount > COALESCE(v_due, 0) + 0.01 THEN
    RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: المبلغ أكبر من المتبقي على الفاتورة (المتبقي %)', COALESCE(v_due,0)
      USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.payments (
    invoice_id, customer_id, amount, payment_method, payment_date,
    reference_number, notes, cash_register_id, tenant_id, created_by
  ) VALUES (
    v_invoice.id,
    (SELECT i.customer_id FROM public.invoices i WHERE i.id = v_invoice.id),
    v_amount,
    v_method::payment_method,
    COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE),
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid,
    v_tenant,
    auth.uid()
  ) RETURNING id, payment_number INTO v_payment_id, v_payment_number;

  v_debit_key := CASE WHEN v_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    CASE WHEN v_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    v_payment_id,
    jsonb_build_object(
      'tenant_id', v_tenant,
      'description', 'سداد على فاتورة ' || COALESCE(v_invoice.invoice_number, v_invoice.id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', v_amount, 'memo', 'تحصيل — ' || COALESCE(v_invoice.invoice_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', v_amount, 'memo', 'ذمم العملاء — ' || COALESCE(v_invoice.invoice_number,''))
      )
    )
  );

  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'payment_number', v_payment_number,
    'journal_id', v_journal
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.create_payment_posted(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_payment_posted(jsonb) TO authenticated;

-- رجوع منح 20261225230000 على post_document_atomic
GRANT EXECUTE ON FUNCTION public.post_document_atomic(text,text,uuid,jsonb) TO authenticated;

COMMIT;
