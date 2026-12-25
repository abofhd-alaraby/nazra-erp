-- 20261225233000_settle_invoices_atomic.sql
--
-- الغرض: تسوية عدة فواتير في معاملة واحدة. كل توزيع = صف payments + قيد، والكل أو لا شيء.
-- قبل كده: MultiInvoiceSettlement.tsx كان بيعمل insert منفصل لكل فاتورة من الواجهة، بلا قيد،
-- وغير ذرّي (فشل في توزيع بيسيب اللي قبله مسجل).
--
-- قرارات صاحب القرار (٢٥ ديسمبر): صف payments لكل فاتورة (مفيش جدول توزيعات) · مفيش خصم
-- ولا فرق: 0 < amount <= المتبقي على الفاتورة · الفواتير بدفعات جزئية مسموحة بحد المتبقي ·
-- payment_method واحد للكل.
--
-- الشكل: p_payload = {customer_id, payment_method, payment_date?, reference_number?, notes?,
--   cash_register_id?, allocations:[{invoice_id, amount}]}
-- بيرجع: jsonb {total, payments:[{payment_id, payment_number, invoice_id, amount, journal_id}]}
--
-- إعادة الاستخدام: منطق «صف دفعة + قيد» اتطلع في _payment_row_and_journal، و
-- create_payment_posted بقت بتناديها بدل ما تكرره. نفس الحراسة ونفس القيود في الاتنين.
--
-- الأقفال: كل الفواتير بتتقفل FOR UPDATE **بترتيب id** قبل أي كتابة — ترتيب ثابت يمنع
-- deadlock بين تسويتين متزامنتين على نفس الفواتير. post_document_atomic بعدها بتاخد
-- advisory lock على المستند ثم قفل الفترة (نفس ترتيب create_payment_posted).

BEGIN;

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

  SELECT i.invoice_number INTO v_invoice_number FROM public.invoices i WHERE i.id = p_invoice_id;

  v_journal := public.post_document_atomic(
    CASE WHEN p_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    v_payment_id,
    jsonb_build_object(
      'tenant_id', p_tenant,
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

-- create_payment_posted: نفس السلوك، بس بقت تنادي المساعد بدل ما تكرر المنطق.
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
  v_due numeric(15,2);
  v_result jsonb;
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

  IF NOT public.check_permission_item('payments.record') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية «تسجيل الدفعات»'
      USING ERRCODE = '42501';
  END IF;

  v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');

  SELECT i.id, i.tenant_id, i.status, i.total_amount INTO v_invoice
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

  -- المتبقي على الفاتورة — نفس تعبير create_payment_posted (20261225232000) بالحرف
  SELECT COALESCE(v_invoice.total_amount,0) - COALESCE(SUM(p.amount),0)
    INTO v_due FROM public.payments p WHERE p.invoice_id = v_invoice.id;
  IF v_amount > COALESCE(v_due, 0) + 0.01 THEN
    RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: المبلغ أكبر من المتبقي على الفاتورة (المتبقي %)', COALESCE(v_due,0)
      USING ERRCODE = 'check_violation';
  END IF;

  v_result := public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method,
    COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE),
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid
  );

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_payment_posted(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_payment_posted(jsonb) TO authenticated, service_role;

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

  IF NOT public.check_permission_item('payments.record') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسوية الفواتير تحتاج صلاحية «تسجيل الدفعات»'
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

    SELECT i.id, i.tenant_id, i.status, i.customer_id, i.total_amount INTO v_inv
      FROM public.invoices i WHERE i.id = (v_alloc->>'invoice_id')::uuid;
    IF v_inv.id IS NULL THEN
      RAISE EXCEPTION 'INVOICE_NOT_FOUND: فاتورة في التوزيعات غير موجودة (%)', v_alloc->>'invoice_id'
        USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.tenant_id IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: الفاتورة % بتاعة شركة تانية', v_inv.id USING ERRCODE = '42501';
    END IF;
    IF v_inv.status = 'cancelled' THEN
      RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة % ملغية', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.customer_id IS DISTINCT FROM v_customer THEN
      RAISE EXCEPTION 'CUSTOMER_MISMATCH: الفاتورة % لعميل تاني', v_inv.id USING ERRCODE = 'check_violation';
    END IF;

    -- نفس تعبير create_payment_posted بالحرف
    SELECT COALESCE(v_inv.total_amount,0) - COALESCE(SUM(p.amount),0)
      INTO v_due FROM public.payments p WHERE p.invoice_id = v_inv.id;
    IF v_amount > COALESCE(v_due, 0) + 0.01 THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: التوزيع على الفاتورة % أكبر من المتبقي (%)', v_inv.id, COALESCE(v_due,0)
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
GRANT EXECUTE ON FUNCTION public.settle_invoices_atomic(jsonb) TO authenticated, service_role;

COMMIT;
