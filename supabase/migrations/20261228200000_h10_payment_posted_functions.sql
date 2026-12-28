-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: e2248cf37832635e06ade5b188a9a1b06f7a8f0f7306683a317d55a2f984f784

-- ============================================================================
-- H10 — مسار الدفع في الريبو: الدالتان اللي بيشتغل بيهم process-payment
-- العيب المقاس (٢٨ ديسمبر): `create_payment_posted` و`_payment_row_and_journal` موجودين
-- في القاعدة الحيّة وفي لقطة الكتالوج، ومش معرّفين في أي ترحيل على main. يعني قاعدة مبنية
-- من الريبو لوحدها مالهاش مسار دفع خالص: الـEdge بينادي دالة مش موجودة.
-- وبناء ٣٢٤ ترحيل بيمرّ من غير ما يمسك ده، لأن ترحيل H08 بيدخل أسماءهم في
-- private.writer_allowlist بصفوف INSERT، والصفوف بتتكتب سواء الدالة موجودة أو لأ.
--
-- المصدر: لقطة الكتالوج الحيّ supabase/migrations/20261218000000_baseline_from_live.sql
-- (فرع chore/install-bundle)، والأجسام منقولة حرفيًا من pg_get_functiondef.
-- بصمة الجسم — للمقارنة مع الحيّ، وللتحقق اللي بيفشل الترحيل:
--   _payment_row_and_journal  sha256 4b0a488bfe182eaa8e280aee6cbe958119a91aa70345df1c9c6a0002ab7aaf75
--                             md5    7ac98fbfdf4616b1d73f096ba3724c56
--   create_payment_posted     sha256 280452d35a69882816e7623615172d9a7decf5a6c0b5721ab8b9281cdbef3b07
--                             md5    c2d0d212a5107956583fb99228ccb258
-- التحقق جوه الترحيل بيقارن md5 (مدمج في بوستجرس) مش sha256، لأن sha256 محتاج pgcrypto
-- ومكان pgcrypto (public ولا extensions) مش مضمون: الترحيل هيفشل بـ«function digest does not exist»
-- على قاعدة pgcrypto فيها في extensions. وده نفس عيلة «بصمة بتتقارن بأبجدية تانية»: شرط بيرمي
-- خطأ غلط بدل ما يحكم. sha256 مسجّل فوق للمقارنة مع الكتالوج الحيّ.
--
-- لا يغيّر أي رقم مالي، ولا يحذف صفوفًا، ولا يلمس RLS ولا سياسة، ولا يعدّل أي دالة تانية.
-- على المنشورة: CREATE OR REPLACE بنفس الجسم = لا تغيير (الدالتان موجودتان بالفعل).
-- على قاعدة مبنية من الريبو: بقت موجودة، وده المقصود.
--
-- فرق واحد مقصود عن الحيّ: search_path بقى 'public', 'pg_temp' بدل 'public'.
-- الجسم (prosrc) ما اتغيّرش ولا حرف، فبصماته فوق لسه صحيحة؛ اللي اتغيّر proconfig بس.
-- السبب: بوستجرس بيفحص المخطط المؤقت الأول لما pg_temp مش مذكورة، فأي مستخدم داخل يقدر
-- يعمل pg_temp.post_document_atomic أو pg_temp._assert_cash_register ويغطي الدالة الحقيقية
-- جوه دالة SECURITY DEFINER بتشتغل بصلاحيات أعلى. ذكرها في الآخر بيقفل ده من غير لمس الجسم.
-- ============================================================================
-- حد التسليم بالنص: **الأجسام منقولة من السيرفر ومتحققة بالبصمة. بلوكات التحقق (VERIFY) والتراجع
-- مكتوبة ومش متشغّلة. الحزمة بلا قياس، ومحتاجة هارنس.**
-- وأخطر من كده: بلوك VERIFY نفسه مش متشغّل، فممكن يفشل في الصياغة وقت التطبيق ويوقف الترحيل.
-- حزمة فيها بلوك تحقق مش متشغّل مش أقوى من حزمة مفيهوش — هي أسوأ، لأنها بتدّي شكل المتحقَّق.

DO $$ BEGIN
  RAISE NOTICE 'H10 execute | db=% | user=% | server=%', current_database(), current_user, current_setting('server_version');
END $$;

-- ---------------------------------------------------------------------------
-- 1) الدالة الداخلية اللي بتكتب الصف وتحدّث الفاتورة وترحّل القيد في نفس المعاملة
-- ---------------------------------------------------------------------------
-- public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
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
revoke all on function public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) from public, anon, authenticated, service_role;
grant EXECUTE on function public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) to postgres;

-- ---------------------------------------------------------------------------
-- 2) الدالة الشرعية اللي بيناديها الـEdge: تحقق كامل ثم تفويض للدالة الداخلية
-- ---------------------------------------------------------------------------
-- public.create_payment_posted(p_payload jsonb)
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
revoke all on function public.create_payment_posted(p_payload jsonb) from public, anon, authenticated, service_role;
grant execute on function public.create_payment_posted(p_payload jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 3) تحقق: موجودين، بنفس التوقيع، SECURITY DEFINER، والجسم فيه تحديث الفاتورة
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_row   oid;
  v_pay   oid;
  v_bad   text := '';
BEGIN
  SELECT p.oid INTO v_row FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = '_payment_row_and_journal'
     AND pg_get_function_identity_arguments(p.oid) =
         'p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid';
  SELECT p.oid INTO v_pay FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'create_payment_posted'
     AND pg_get_function_identity_arguments(p.oid) = 'p_payload jsonb';

  IF v_row IS NULL THEN v_bad := v_bad || ' _payment_row_and_journal'; END IF;
  IF v_pay IS NULL THEN v_bad := v_bad || ' create_payment_posted'; END IF;
  IF v_bad <> '' THEN
    RAISE EXCEPTION 'H10 VERIFY FAILED: دوال مش موجودة أو توقيع مختلف:%', v_bad;
  END IF;

  IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_row)
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_pay) THEN
    RAISE EXCEPTION 'H10 VERIFY FAILED: الدوال لازم تكون SECURITY DEFINER';
  END IF;

  -- اللي بيمنع العطل الأصلي: تحديث الفاتورة لازم يكون جوه نفس الدالة
  IF (SELECT prosrc FROM pg_proc WHERE oid = v_row) NOT LIKE '%UPDATE public.invoices%paid_amount%' THEN
    RAISE EXCEPTION 'H10 VERIFY FAILED: _payment_row_and_journal مش بتحدّث invoices.paid_amount';
  END IF;

  -- البصمة شرط بيفشل، مش رقم بيتطبع. المقارنة بـmd5 لأنه مدمج في بوستجرس ومحتاجش امتداد،
  -- فمفيش حالة تفشل فيها الحزمة بسبب مكان pgcrypto. sha256 مسجّل في الهيدر للمقارنة مع الحيّ.
  IF md5((SELECT prosrc FROM pg_proc WHERE oid = v_row)) <> '7ac98fbfdf4616b1d73f096ba3724c56' THEN
    RAISE EXCEPTION 'BODY CHANGED: _payment_row_and_journal — expected % got %', '7ac98fbfdf4616b1d73f096ba3724c56', md5((SELECT prosrc FROM pg_proc WHERE oid = v_row));
  END IF;
  IF md5((SELECT prosrc FROM pg_proc WHERE oid = v_pay)) <> 'c2d0d212a5107956583fb99228ccb258' THEN
    RAISE EXCEPTION 'BODY CHANGED: create_payment_posted — expected % got %', 'c2d0d212a5107956583fb99228ccb258', md5((SELECT prosrc FROM pg_proc WHERE oid = v_pay));
  END IF;

  RAISE NOTICE 'H10 VERIFY | bodies match the header fingerprint (md5)';
END $$;
