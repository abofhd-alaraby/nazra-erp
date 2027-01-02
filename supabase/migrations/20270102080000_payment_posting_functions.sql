-- 20270102080000 · دوال ترحيل الدفعة: التعريف المنشور يدخل المستودع
--
-- ثلاث دوال موجودة على المنشورة ومش في المستودع، وواحدة منهم بتتنداء من كود
-- المستودع نفسه:
--   public.create_payment_posted(p_payload jsonb)   ← process-payment + secureOperations + PaymentFormDialog
--   public._payment_row_and_journal(...)            ← بتستدعيها create_payment_posted
--   public._assert_cash_register(...)               ← بتستدعيها create_payment_posted
--
-- يعني أي قاعدة مبنية من المستودع كانت كل دفعة فيها بتفشل: الدالة مش موجودة.
-- التعريفات متسحبة من المنشورة بـpg_get_functiondef، مش مكتوبة من الذاكرة.
--
-- الصلاحيات: الدالتين الداخليتين كانتا هتتولد على أي بناء جديد بـEXECUTE لـPUBLIC
-- (ده الافتراضي في Postgres)، يعني anon و authenticated يقدروا ينادوهم عبر
-- PostgREST ويتخطّوا كل فحوصات create_payment_posted. القسم الأخير بيقفل ده صريح
-- بدل ما يعتمد على حالة قاعدة موجودة.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

CREATE OR REPLACE FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
$function$

;

CREATE OR REPLACE FUNCTION public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_payment_id uuid;
  v_payment_number text;
  v_journal uuid;
  v_debit_key text;
  v_invoice_number text;
BEGIN
  -- حارس تبعية: الدالة دي بتكتب على فاتورة، ومش بتاخد المستأجر من الجلسة.
  -- create_payment_posted بتتحقق قبلها، والحارس هنا يمنع أي نداء داخلي مستقبلي
  -- إنه يكتب على فاتورة شركة تانية بمعرّف شركة غلط.
  IF (SELECT i.tenant_id FROM public.invoices i WHERE i.id = p_invoice_id) IS DISTINCT FROM p_tenant THEN
    RAISE EXCEPTION 'INVOICE_TENANT_MISMATCH: الفاتورة مش تابعة للشركة الممرّرة'
      USING ERRCODE = '42501';
  END IF;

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

  -- مفيش كتابة على invoices.paid_amount هنا — عن قصد.
  -- الحارس zzz_guard_invoice_paid_amount بيرجّع العمودين لقيمتهم القديمة ويرمي
  -- RAISE NOTICE (مش exception) لأي كاتب غير معتمد، والتريجر
  -- trg_sync_invoice_paid_amount على payments بيعيد الحساب عبر
  -- public.recompute_invoice_paid_amount بعد إدخال الدفعة. الكتابة المباشرة هنا
  -- كانت بتقرا paid_amount بعد ما التريجر عدّله، فبتحسب الضعف (١٠٠ + ١٠٠ = ٢٠٠
  -- على فاتورة ٢٠٠)، وبعدين الحارس بيرميها في صمت. السطر اتشال عشان محدش
  -- يقراه ويفتكر إنه هو اللي بيكتب.
  SELECT i.invoice_number INTO v_invoice_number
    FROM public.invoices i WHERE i.id = p_invoice_id;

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
$function$

;

CREATE OR REPLACE FUNCTION public.create_payment_posted(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant uuid;
  v_invoice record;
  v_amount numeric(15,2);
  v_method text;
  v_payment_date date;
  v_due numeric(15,2);
  v_payload_customer uuid;
  v_invoice_id uuid;
  v_register uuid;
BEGIN
  PERFORM set_config('app.writer', 'create_payment_posted', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: create_payment_posted بتحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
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

  -- تحويلات محروسة: قيمة غلط بترجّع كود مفهوم بدل خطأ cast خام بيطلع للمستخدم
  -- بصيغة Postgres الداخلية (invalid input syntax for type ...).
  BEGIN
    v_invoice_id := NULLIF(p_payload->>'invoice_id','')::uuid;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_INVOICE_ID: invoice_id مش معرّف صالح' USING ERRCODE = 'check_violation';
  END;

  BEGIN
    v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: المبلغ مش رقم صالح' USING ERRCODE = 'check_violation';
  END;
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  BEGIN
    v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash')::public.payment_method::text;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_METHOD: طريقة الدفع مش من القيم المسموحة' USING ERRCODE = 'check_violation';
  END;

  BEGIN
    v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_DATE: تاريخ الدفعة مش تاريخ صالح' USING ERRCODE = 'check_violation';
  END;

  BEGIN
    v_payload_customer := NULLIF(p_payload->>'customer_id','')::uuid;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_CUSTOMER_ID: customer_id مش معرّف صالح' USING ERRCODE = 'check_violation';
  END;

  BEGIN
    v_register := NULLIF(p_payload->>'cash_register_id','')::uuid;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_datetime_format THEN
    RAISE EXCEPTION 'INVALID_CASH_REGISTER_ID: cash_register_id مش معرّف صالح' USING ERRCODE = 'check_violation';
  END;

  SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
         COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
    INTO v_invoice
    FROM public.invoices i
   WHERE i.id = v_invoice_id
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
  -- مقارنة تامة: مفيش تسامح سنت. أي زيادة بتخلّي paid_amount يعدّي total_amount،
  -- والفرق بيظهر بعدين كرصيد دائن مش مبرَّر على الفاتورة.
  IF v_amount > v_due THEN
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

  -- الخزنة: النقدي لازم صندوق نشط من نفس الشركة.
  -- وغير النقدي: لو اتبعت صندوق، لازم يكون من نفس الشركة برضه — من غير كده
  -- دفعة بنكية تقدر تشاور على صندوق شركة تانية.
  IF v_method = 'cash' THEN
    IF v_register IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: الدفعة النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, v_register);
  ELSIF v_register IS NOT NULL THEN
    PERFORM public._assert_cash_register(v_tenant, v_register);
  END IF;

  RETURN public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method, v_payment_date,
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    v_register
  );
END;
$function$

;

-- الصلاحيات: صريحة، مش موروثة من حالة قاعدة موجودة.
-- create_payment_posted بتنادَيها من process-payment بجلسة المستخدم، فبتفضل لـauthenticated.
-- الدالتين الداخليتين مفيش حد برّه القاعدة بيسطدعهم.
revoke all on function public.create_payment_posted(jsonb) from public, anon, authenticated;
revoke all on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) from public, anon, authenticated;
revoke all on function public._assert_cash_register(uuid, uuid) from public, anon, authenticated;
grant execute on function public.create_payment_posted(jsonb) to authenticated;
