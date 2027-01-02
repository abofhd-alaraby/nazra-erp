-- Payment posting by destination of the money.
--
-- رقم الملف 20270102200000 مقصود: 20270102080000_payment_posting_functions على main بيعيد
-- تعريف نفس الدالتين بالسلوك القديم. أي بناء بيرتّب المصادر بالتاريخ كان هيطبّق القديم
-- بعد الجديد لو التغيير ده فضل في 20261230160000 — والإصلاح بيتمسح بصمت. الملف ده بعد
-- 20270102080000 فبياخد الآخر.
--
-- Rule applied:
-- الوجهة = مكان الاستلام: صندوق ممرَّر ⇒ CASH (1110)، بلا صندوق ⇒ BANK (1120).
-- الحد: كاتب حركة الخزنة على المنشورة بيتعامل مع الطريقة 'cash' بس، فتمرير صندوق لغير
-- النقدي بيترفض بـREGISTER_NOT_ALLOWED بدل ما يكتب قيد نقدية بلا حركة خزنة.
--
--   cash            -> CASH (1110). On the published database the drawer movement follows, from
--                      trg_sync_payment_cash_movement (AFTER INSERT OR DELETE ON payments →
--                      sync_payment_cash_movement()). Measured there: cash_transactions carries
--                      133 rows with reference_type='payment' totalling 6,021,063.26, one for each
--                      of the 133 cash payments.
--
--                      On a build from this repository the movement does NOT happen, and that is
--                      not this migration's doing: sync_payment_cash_movement() and its trigger
--                      exist only on the published database and in no migration here. So the same
--                      cash receipt writes a drawer movement in production and writes none in a
--                      build. Recorded as an open item: versioning that writer is its own change.
--
--   bank_transfer   -> BANK (1120): the money reached the bank
--   advance_payment -> BANK (1120): real money received earlier that no path had recorded
--   installment     -> BANK (1120): each instalment is collected at the moment it is recorded
--   credit          -> no journal at all: no money is received. The function rejects it as a receipt.
--
-- No new account and no new posting key. Account 2140 and the CUSTOMER_CREDIT key that an earlier
-- draft of this package introduced are withdrawn for a measured reason, not a policy decision:
-- no path records money received before an invoice exists. create_payment_posted refuses any
-- payment without invoice_id, and _payment_row_and_journal is the only writer of payments and
-- takes invoice_id as required. So there is no moment at which a liability account could be debited.
-- A "receipt before invoice" path (which would credit such a liability) is an open question with
-- the product owner and is not part of this migration.
--
-- حد معروف: النظام مابيسجّلش «أنهي بنك» — `payments` مالهاش `bank_account_id` وجدول `bank_accounts` فاضي.
-- فـ1120 حساب بنك تجميعي، والتفصيل محتاج حقل جديد (بند منفصل، مش جزء من الميجريشن دي).

SET lock_timeout = '5s';

-- ١) create_payment_posted: لا افتراضي، وآجل مرفوض كدفعة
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

  -- طريقة الدفع: مفيش افتراضي. الفاضية تترفض، والمجهولة ترفض.
  -- 'credit' is not a receipt: it means no money is received and the invoice stays on the customer.
  v_method := NULLIF(btrim(p_payload->>'payment_method'), '');
  IF v_method IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_REQUIRED: طريقة الدفع مطلوبة'
      USING ERRCODE = 'check_violation',
            DETAIL = 'مفيش قيمة افتراضية: المستخدم لازم يختار واحدة من الأربعة';
  END IF;
  IF v_method = 'credit' THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_NOT_A_RECEIPT: «آجل» مش طريقة تحصيل — مفيش فلوس داخلة. سجّل شروط الدفع على الفاتورة، ومتسجّلش دفعة.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_method NOT IN ('cash', 'bank_transfer', 'advance_payment', 'installment') THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_INVALID: طريقة الدفع غير معروفة'
      USING ERRCODE = 'check_violation',
            DETAIL = format('القيمة المرسلة: %s · المقبول: cash · bank_transfer · advance_payment · installment', v_method);
  END IF;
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

  -- الخزنة: بتحدد مكان استلام الفلوس، فقواعدها مرتبطة بالطريقة:
  --   cash            ⇒ الصندوق إلزامي (الفلوس نقدًا، فلازم يتحدد فين دخلت)
  --   غير النقدي      ⇒ ممنوع تمرير صندوق. مش تفضيل: كاتب حركة الخزنة على المنشورة
  --                      (sync_payment_cash_movement، AFTER INSERT ON payments) بيتعامل مع
  --                      الطريقة 'cash' بس. تمرير صندوق لطريقة تانية بيكتب قيد CASH بلا
  --                      حركة خزنة — قيد بيقول إن الدرج زاد والدرج ما اتلمسش. رفض صريح
  --                      أحسن من صمت، لحد ما الكاتب ده يتسجّل في المستودع ويتوسّع.
  IF v_method = 'cash' THEN
    IF NULLIF(p_payload->>'cash_register_id','') IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: الدفعة النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, (p_payload->>'cash_register_id')::uuid);
  ELSIF NULLIF(p_payload->>'cash_register_id','') IS NOT NULL THEN
    RAISE EXCEPTION 'REGISTER_NOT_ALLOWED: الصندوق للنقدي بس — كاتب حركة الخزنة بيتعامل مع النقدي، فتمرير صندوق لطريقة % بيكتب قيد نقدية بلا حركة خزنة', v_method
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method, v_payment_date,
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid
  );
END;
$function$;

-- ٢) _payment_row_and_journal: الحساب = مكان الفلوس، وآجل بلا قيد
CREATE OR REPLACE FUNCTION public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
 RETURNS jsonb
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
  -- حساب المدين = المكان اللي الفلوس دخلته فعلًا. مفيش ELSE: طريقة مش معروفة = استثناء.
  -- Debit account = where the money actually went: cash -> CASH; bank transfer, advance payment
  -- and instalment -> BANK. Credit has no money and is rejected above.
  -- الوجهة = مكان استلام الفلوس، مش اسم الطريقة. تقسيط محصّل في الدرج مش بنك حتى لو اسمه «تقسيط».
  -- المدين بيتحدد بوجود صندوق (الفلوس دخلت الدرج) مش بقيمة p_method.
  v_debit_key := CASE WHEN p_register IS NOT NULL THEN 'CASH' ELSE 'BANK' END;
  IF p_method = 'credit' THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_NOT_A_RECEIPT: «آجل» مش تحصيل — مفيش فلوس داخلة ومفيش مكان استلام.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_debit_key IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_NOT_A_RECEIPT: طريقة الدفع % مالهاش حساب فلوس معلن — مفيش قيد.', p_method
      USING ERRCODE = 'check_violation';
  END IF;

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

-- الصلاحيات: صريحة، مش موروثة من حالة قاعدة موجودة.
-- نفس الكتلة اللي في 20270102080000 — من غيرها CREATE OR REPLACE بيحافظ على الـACL القديم،
-- والدالة الداخلية تفضل مكشوفة لأدوار ما المفروض توصلهاش.
revoke all on function public.create_payment_posted(jsonb) from public, anon, authenticated;
revoke all on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) from public, anon, authenticated;
grant execute on function public.create_payment_posted(jsonb) to authenticated;
