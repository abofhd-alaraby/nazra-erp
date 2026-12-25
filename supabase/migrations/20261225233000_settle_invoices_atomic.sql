-- 20261225233000_settle_invoices_atomic.sql
--
-- الغرض: تسوية عدة فواتير في معاملة واحدة — صف payments + قيد لكل فاتورة، والكل أو لا شيء.
-- قبل كده: MultiInvoiceSettlement.tsx كان بيعمل insert منفصل لكل فاتورة من الواجهة، بلا قيد،
-- وغير ذرّي، وبيكتب payment_number فاضي (بيتجاوز الترقيم الموحّد).
--
-- قرارات صاحب القرار (٢٥ ديسمبر): صف payments لكل فاتورة (مفيش جدول توزيعات) · مفيش خصم ولا
-- فرق: 0 < amount ≤ المتبقي · الفواتير بدفعات جزئية مسموحة بحد المتبقي · payment_method واحد للكل.
--
-- الشكل: p_payload = {customer_id, payment_method, payment_date?, reference_number?, notes?,
--   cash_register_id?, allocations:[{invoice_id, amount}]}
-- بيرجع: jsonb {total, count, payments:[{payment_id, payment_number, invoice_id, amount, journal_id}]}
--
-- ★ إصلاحان جوهريان مع التسوية:
--   ١) المساعد _payment_row_and_journal بقى بيحدّث invoices.paid_amount وpayment_status في نفس
--      المعاملة. الـEdge القديم (main) كان بيعمل التحديث ده بعد الإدخال، وv7 شاله لما نقل التسجيل
--      للدالة — يعني بعد v7 الفواتير كانت هتفضل pending/paid_amount=0 وكل التقارير
--      (get_unpaid_invoices_summary / get_customer_aging) تبقى غلط. التحديث هنا جوه المعاملة
--      أنضف من الـEdge: فشل القيد بيرجّعه هو كمان.
--   ٢) journal_date بقى بيتبعت من تاريخ الدفعة، مش تاريخ النهارده — قبل كده القيد كان بيتسجل
--      بتاريخ مختلف عن تاريخ الدفعة، وقفل الفترة كان بيتفحص على التاريخ الغلط.
--
-- المتبقي بيتحسب: total_amount - paid_amount. ده تعبير النظام نفسه (get_unpaid_invoices_summary،
-- get_customer_aging)، وpaid_amount بيدخل فيه إشعارات الدائن (confirm_credit_note بيزوّدها)
-- والدفعات (المساعد بيزوّدها) — فمفيش حساب خاص بيا.
--
-- الصلاحية: check_section_permission(auth.uid(),'payments','create') — نفس اللي الـEdge بيستخدمه
-- النهارده بالحرف. مفيش مفتاح payments.record في permission_catalog، ومفيش اختراع مفتاح جديد.
--
-- الأقفال: كل الفواتير بتتقفل FOR UPDATE بترتيب id قبل أي كتابة (ترتيب ثابت = مفيش deadlock)،
-- وبعدها post_document_atomic بتاخد advisory lock على المستند ثم قفل الفترة.
--
-- ★ الثغرة اللي بتتقفل هنا: 20261225230000 بتمنح authenticated EXECUTE على post_document_atomic.
-- الدالة جوّاها فحص شركة وفحص تكرار، لكن مفيش فحص صلاحية — أي مستخدم مسجّل يقدر يناديها مباشرة
-- ويكتب قيد بأي حسابات في شركته (مدين/دائن اللي هو عايزهم).
--
-- جرد المستدعين قبل سحب المنح (مقاس، مش تقدير):
--   • القاعدة: **٥ دوال** بتنادي post_document_atomic — approve_invoice_posted،
--     approve_expense_posted، record_payment_posted، save_invoice_with_items،
--     _payment_row_and_journal. كلهم SECURITY DEFINER ومالكهم postgres، فبينفّذوا بصلاحية
--     المالك ومش محتاجين منح للمستخدم.
--     (تصحيح: النسخة القديمة من الرأس كانت بتقول ٧ وتضم create_journal_for_delivery_note و
--      create_journal_for_goods_receipt — الاتنين **مش بينادوا** الدالة؛ ذكرها في جسمهم تعليق بس.
--      الطريقة: شيل التعليقات من prosrc الأول ثم مطابقة 'name\s*\(' — مش ILIKE على الجسم كله.)
--   • الواجهة: موديول واحد بس بيستدعي الـRPC من المتصفح — src/lib/financial-engine/dispatcher.ts
--     (postDocument). مفيش أي ملف في التطبيق بيستورده؛ اللي بيستورده ٣ ملفات اختبار، وكلها
--     بتستخدم resolvePostingPayload النقي من غير نداء قاعدة حقيقي.
-- النتيجة: سحب المنح مابيكسرش أي مسار شغّال. لو postDocument رجع يتستخدم في التطبيق، النداء
-- هيفشل بـpermission denied — الحل ساعتها غلاف SECURITY DEFINER بفحص صلاحية، مش منح المستخدم.

BEGIN;

-- ===== ٠) تحقق الخزنة (مشترك) + قفل تعديل الدفعة المرحّلة =====
CREATE OR REPLACE FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  SELECT r.id, r.tenant_id, r.is_active INTO v_reg
    FROM public.cash_registers r WHERE r.id = p_register;

  IF v_reg.id IS NULL THEN
    RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
  END IF;
  IF v_reg.tenant_id IS DISTINCT FROM p_tenant THEN
    RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
  END IF;
  IF NOT v_reg.is_active THEN
    RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول — افتحه أو اختار صندوق تاني'
      USING ERRCODE = 'check_violation';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public._assert_cash_register(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;

-- قفل تعديل الدفعة المرحّلة: المبلغ/الطريقة/الخزنة. قبل كده الخزنة مكانت مقفولة، فتغييرها
-- بعد الترحيل كان بيسيب حركة خزنة على صندوق قديم — إعادة مزامنة صامتة. دلوقتي ممنوع.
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
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== ١) المساعد: صف دفعة + تحديث الفاتورة + قيد، في نفس المعاملة =====
CREATE OR REPLACE FUNCTION public._payment_row_and_journal(
  p_tenant uuid,
  p_invoice_id uuid,
  p_amount numeric,
  p_method text,
  p_payment_date date,
  p_reference text,
  p_notes text,
  p_register uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_payment_id uuid;
  v_payment_number text;
  v_journal uuid;
  v_debit_key text;
  v_invoice_number text;
  v_total numeric(15,2);
  v_paid numeric(15,2);
  v_new_paid numeric(15,2);
  v_new_status public.payment_status;
BEGIN
  v_debit_key := CASE WHEN p_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  INSERT INTO public.payments (
    invoice_id, customer_id, amount, payment_method, payment_date,
    reference_number, notes, cash_register_id, tenant_id, created_by
  ) VALUES (
    p_invoice_id,
    (SELECT i.customer_id FROM public.invoices i WHERE i.id = p_invoice_id),
    p_amount,
    p_method::payment_method,
    p_payment_date,
    p_reference,
    p_notes,
    p_register,
    p_tenant,
    auth.uid()
  ) RETURNING id, payment_number INTO v_payment_id, v_payment_number;

  -- تحديث الفاتورة في نفس المعاملة (كان شغل الـEdge قبل v7، وشاله v7 بالغلط)
  SELECT i.invoice_number, COALESCE(i.total_amount,0), COALESCE(i.paid_amount,0)
    INTO v_invoice_number, v_total, v_paid
    FROM public.invoices i WHERE i.id = p_invoice_id;

  v_new_paid := v_paid + p_amount;
  v_new_status := CASE
    WHEN v_new_paid >= v_total THEN 'paid'::public.payment_status
    WHEN v_new_paid > 0        THEN 'partial'::public.payment_status
    ELSE 'pending'::public.payment_status
  END;

  UPDATE public.invoices i
     SET paid_amount = v_new_paid,
         payment_status = v_new_status
   WHERE i.id = p_invoice_id;

  v_journal := public.post_document_atomic(
    CASE WHEN p_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    v_payment_id,
    jsonb_build_object(
      'tenant_id', p_tenant,
      'journal_date', p_payment_date,
      'description', 'سداد على فاتورة ' || COALESCE(v_invoice_number, p_invoice_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', p_amount, 'memo', 'تحصيل — ' || COALESCE(v_invoice_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', p_amount, 'memo', 'ذمم العملاء — ' || COALESCE(v_invoice_number,''))
      )
    )
  );

  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'payment_number', v_payment_number,
    'invoice_id', p_invoice_id,
    'amount', p_amount,
    'journal_id', v_journal
  );
END;
$function$;

REVOKE ALL ON FUNCTION public._payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) FROM PUBLIC, anon, authenticated, service_role;

-- ===== ٢) create_payment_posted: نفس العقد، بس بيستخدم المساعد =====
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
  v_amount numeric(15,2);
  v_method text;
  v_payment_date date;
  v_due numeric(15,2);
  v_payload_customer uuid;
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

  -- نفس سياسة الـEdge بالحرف: صلاحية قسم المدفوعات (create)
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  IF NULLIF(p_payload->>'invoice_id','') IS NULL THEN
    RAISE EXCEPTION 'INVOICE_REQUIRED: كل دفعة لازم تكون على فاتورة — invoice_id إلزامي'
      USING ERRCODE = 'check_violation';
  END IF;

  v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_payload_customer := NULLIF(p_payload->>'customer_id','')::uuid;

  SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
         COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
    INTO v_invoice
    FROM public.invoices i
   WHERE i.id = (p_payload->>'invoice_id')::uuid
   FOR UPDATE;

  IF v_invoice.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;
  IF v_invoice.tenant_id IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.is_approved_invoice(v_invoice.status, v_invoice.approval_status) THEN
    RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة مش معتمدة (الحالة % / %) — اعتمدها الأول',
      COALESCE(v_invoice.status::text,'<NULL>'), COALESCE(v_invoice.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_payload_customer IS NOT NULL AND v_payload_customer IS DISTINCT FROM v_invoice.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_MISMATCH: عميل الدفعة مختلف عن عميل الفاتورة'
      USING ERRCODE = 'check_violation';
  END IF;

  -- المتبقي بتعبير النظام: total_amount - paid_amount (بيشمل إشعارات الدائن والدفعات)
  v_due := v_invoice.total_amount - v_invoice.paid_amount;
  IF v_due <= 0 THEN
    RAISE EXCEPTION 'INVOICE_PAID: الفاتورة مسددة بالكامل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_amount > v_due + 0.01 THEN
    RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: المبلغ أكبر من المتبقي على الفاتورة (المتبقي %)', v_due
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF NULLIF(p_payload->>'cash_register_id','') IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: الدفعة النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, (p_payload->>'cash_register_id')::uuid);
  END IF;

  RETURN public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method, v_payment_date,
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.create_payment_posted(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_payment_posted(jsonb) TO authenticated;

-- ===== ٣) settle_invoices_atomic =====
CREATE OR REPLACE FUNCTION public.settle_invoices_atomic(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_method text;
  v_customer uuid;
  v_payment_date date;
  v_register uuid;
  v_reference text;
  v_notes text;
  v_alloc jsonb;
  v_ids uuid[];
  v_inv record;
  v_amount numeric(15,2);
  v_due numeric(15,2);
  v_total numeric(15,2) := 0;
  v_payments jsonb := '[]'::jsonb;
  v_count int := 0;
BEGIN
  PERFORM set_config('app.writer', 'settle_invoices_atomic', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: settle_invoices_atomic تحتاج هوية مستخدم — مفيش تسوية بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسوية الفواتير تحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  v_customer := NULLIF(p_payload->>'customer_id','')::uuid;
  IF v_customer IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_REQUIRED: لازم تحديد العميل' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_register := NULLIF(p_payload->>'cash_register_id','')::uuid;
  v_reference := NULLIF(p_payload->>'reference_number','');
  v_notes := NULLIF(p_payload->>'notes','');

  IF jsonb_typeof(p_payload->'allocations') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_payload->'allocations') = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيعات في الطلب' USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF v_register IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: التسوية النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, v_register);
  END IF;

  -- ترتيب ثابت للقفل: نفس ترتيب id في كل الجلسات، فمفيش deadlock بين تسويتين متزامنتين.
  SELECT array_agg(DISTINCT (a->>'invoice_id')::uuid) INTO v_ids
    FROM jsonb_array_elements(p_payload->'allocations') a;
  IF v_ids IS NULL OR array_length(v_ids,1) <> jsonb_array_length(p_payload->'allocations') THEN
    RAISE EXCEPTION 'DUPLICATE_INVOICE: نفس الفاتورة متكررة في التوزيعات — اجمعها في توزيع واحد'
      USING ERRCODE = 'check_violation';
  END IF;

  PERFORM 1 FROM public.invoices i WHERE i.id = ANY(v_ids) ORDER BY i.id FOR UPDATE;

  FOR v_alloc IN SELECT a FROM jsonb_array_elements(p_payload->'allocations') a ORDER BY (a->>'invoice_id')::uuid LOOP
    v_amount := round(COALESCE((v_alloc->>'amount')::numeric, 0), 2);
    IF v_amount <= 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: توزيع بمبلغ غير موجب' USING ERRCODE = 'check_violation';
    END IF;

    SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
           COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
      INTO v_inv
      FROM public.invoices i WHERE i.id = (v_alloc->>'invoice_id')::uuid;
    IF v_inv.id IS NULL THEN
      RAISE EXCEPTION 'INVOICE_NOT_FOUND: فاتورة في التوزيعات غير موجودة (%)', v_alloc->>'invoice_id'
        USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.tenant_id IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: الفاتورة % بتاعة شركة تانية', v_inv.id USING ERRCODE = '42501';
    END IF;
    IF NOT public.is_approved_invoice(v_inv.status, v_inv.approval_status) THEN
      RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة % مش معتمدة', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.customer_id IS DISTINCT FROM v_customer THEN
      RAISE EXCEPTION 'CUSTOMER_MISMATCH: الفاتورة % لعميل تاني', v_inv.id USING ERRCODE = 'check_violation';
    END IF;

    v_due := v_inv.total_amount - v_inv.paid_amount;
    IF v_due <= 0 THEN
      RAISE EXCEPTION 'INVOICE_PAID: الفاتورة % مسددة بالكامل', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_amount > v_due + 0.01 THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: التوزيع على الفاتورة % أكبر من المتبقي (%)', v_inv.id, v_due
        USING ERRCODE = 'check_violation';
    END IF;

    v_payments := v_payments || jsonb_build_array(
      public._payment_row_and_journal(v_tenant, v_inv.id, v_amount, v_method,
        v_payment_date, v_reference, v_notes, v_register)
    );
    v_total := v_total + v_amount;
    v_count := v_count + 1;
  END LOOP;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيع صالح' USING ERRCODE = 'check_violation';
  END IF;

  RETURN jsonb_build_object('total', v_total, 'count', v_count, 'payments', v_payments);
END;
$function$;

REVOKE ALL ON FUNCTION public.settle_invoices_atomic(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.settle_invoices_atomic(jsonb) TO authenticated;

-- ===== ٤) حركة الخزنة للدفعة النقدية =====
-- ثغرة تانية: payments.cash_register_id كان بيتخزن ومحدش بيحرّك الخزنة بيه — المصروف عنده
-- trigger (trg_sync_expense_cash_movement) بيكتب cash_transactions، والدفعة مفيش. يعني دفعة
-- نقدية كانت بتزوّد قيد CASH من غير ما رصيد الصندوق يتحرك. التريجر ده بيعمل نفس اللي بيحصل
-- للمصروف: صف income عند الإدخال (لو فيه صندوق)، ومسحه عند الحذف. الرصيد نفسه بيتحسب في
-- cash_transaction_sync_register + pin_cash_register_balance — مش بنكتبه هنا.
CREATE OR REPLACE FUNCTION public.sync_payment_cash_movement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- حركة للنقدي بس: أي طريقة دفع تانية مالهاش أثر على الخزنة حتى لو الحقل اتملى
    IF NEW.payment_method <> 'cash'::public.payment_method OR NEW.cash_register_id IS NULL THEN
      RETURN NULL;
    END IF;

    PERFORM 1 FROM public.cash_registers r WHERE r.id = NEW.cash_register_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
    END IF;

    -- ★ idempotency جوه التريجر: لو فيه حركة لنفس الدفعة، مفيش إدخال تاني ومفيش خطأ.
    -- الفحص هنا مش بره، عشان لو كاتب قديم لسه شغال بعد التريجر مايعملش تكرار.
    IF EXISTS (
      SELECT 1 FROM public.cash_transactions t
       WHERE t.reference_type = 'payment' AND t.reference_id = NEW.id
    ) THEN
      RETURN NULL;
    END IF;

    INSERT INTO public.cash_transactions (
      tenant_id, register_id, transaction_type, amount, balance_after,
      reference_type, reference_id, description, created_by
    ) VALUES (
      NEW.tenant_id, NEW.cash_register_id, 'income', NEW.amount, 0,
      'payment', NEW.id,
      'تحصيل: ' || COALESCE(NEW.payment_number, NEW.id::text), NEW.created_by
    );
    RETURN NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'payment' AND t.reference_id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_payment_cash_movement() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS trg_sync_payment_cash_movement ON public.payments;
CREATE TRIGGER trg_sync_payment_cash_movement
  AFTER INSERT OR DELETE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.sync_payment_cash_movement();

-- ===== ٥) سد ثغرة المنح المباشر على post_document_atomic =====
-- كل المستدعين الحقيقيين SECURITY DEFINER وبينفّذوا بصلاحية المالك، فمفيش حاجة لمستخدم مسجّل
-- ينادي الدالة مباشرة. بعد السحب: النداء المباشر بجلسة authenticated بيرجع permission denied،
-- والمسارات الثلاثة (دفعة / مصروف / تسوية) لسه شغالة — مقاس.
REVOKE EXECUTE ON FUNCTION public.post_document_atomic(text,text,uuid,jsonb) FROM authenticated;

-- ===== ٦) تجميد كتابة النقدية — من نفس الترانساكشن اللي بيبدأ فيه الخطر =====
-- الخطر بيبدأ هنا: التريجر `trg_sync_payment_cash_movement` بقى بيكتب حركة الكاش، والكاتب
-- اليدوي في `save_invoice_with_items` لسه موجود — فأي حفظ نقدي من اللحظة دي بيكتب **حركتين**.
-- عشان كده التجميد بيدخل **جوه نفس ترانساكشن 233000**، مش في مرحلة بعدها: مفيش لحظة تكون
-- فيها القاعدة في حالة «تريجر جديد + كاتب قديم» ومفتوحة للكتابة النقدية.
--
-- التجميد بيتشال في نهاية 20261225236000 فقط. لو أي خطوة بعده فشلت، التجميد بيفضل مركّب —
-- وده مقصود: وقوف الكاش أأمن من كتابة مزدوجة. مسار التعافي: recovery_after_236000_failure.md
CREATE OR REPLACE FUNCTION public.block_cash_writes_during_window()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO 'public'
AS $freeze$
BEGIN
  IF NEW.payment_method = 'cash'::public.payment_method THEN
    RAISE EXCEPTION 'CASH_WRITE_FREEZE: حفظ الفواتير والدفعات النقدية موقوف لحد ما 20261225236000 يكتمل'
      USING ERRCODE = 'check_violation',
            HINT = 'التجميد بيتشال أوتوماتيك في نهاية 20261225236000. غير النقدي شغال عادي.';
  END IF;
  RETURN NEW;
END;
$freeze$;

REVOKE ALL ON FUNCTION public.block_cash_writes_during_window() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS zz_cash_write_freeze ON public.payments;
CREATE TRIGGER zz_cash_write_freeze
  BEFORE INSERT ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.block_cash_writes_during_window();


COMMIT;
