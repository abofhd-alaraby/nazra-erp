-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: a60baecb2e332a09bcfb54d7ec3957e1844f75810637c16841018edc2a7aded0

-- =====================================================================
-- Nazra ERP - pkg-payment-counter-lock-order
-- ترتيب قفل عدّاد أرقام الدفع قبل صفوف الفواتير
-- =====================================================================
-- Measured defect, reproduced: two production paths take two rows in opposite order.
--   settle_invoices_atomic   : locks invoices (ORDER BY id) -> inserts payments -> PAY counter row
--   _payment_row_and_journal : inserts payments first -> PAY counter row (assign_doc_number)
--                                                       -> then updates the invoice row
-- 8 concurrent sessions on one customer/invoice:
--   BEFORE: 25 x 40P01 in 5 rounds (40 sessions)
--   AFTER : 0 x 40P01 in 5 rounds (40 sessions)
--
-- Not a customer-row fix: an earlier attempt took the customer lock first, and also
-- tried FOR NO KEY UPDATE on lock_customer_for_doc. Measured 15 -> 13 -> 14 -> 15,
-- i.e. noise. Discarded, not shipped.
--
-- The counter row: next_doc_number is called by assign_doc_number('PAY',
-- 'payment_number', '') — the third argument (date column) is EMPTY for payments,
-- so the year always comes from now(). Measured: a payment dated 2025-06-15
-- incremented the 2026 row (241 -> 242) and created no 2025 row. The lock below
-- therefore targets exactly the row the trigger will take.
--
-- search_path: both bodies keep 'public', 'pg_temp' (the payment-path package
-- already set it; rewriting the body must not revert that fix).
--
-- Measurement class: REPRODUCED BEFORE, ZERO AFTER.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('nazra-pkg-payment-counter-lock-order'));

DO $E_GUARD$
DECLARE
  i int; v_fn text; v_eraw text; v_esig text; v_raw text; v_sig text;
  v_expected text[][] := ARRAY[
    ['settle_invoices_atomic(p_payload jsonb)','bd4a41cfa232e755617a466c9a78604e00ae3ba5c56983c7421ec501ca3f9d95','ebfb508229c23d81344622bef704bb7cd54fdd2c70d7b19898f88afbe92ecec9'],
    ['create_payment_posted(p_payload jsonb)','280452d35a69882816e7623615172d9a7decf5a6c0b5721ab8b9281cdbef3b07','27403c1c04310be0ec579127920227a37f4aa3d87b8d8d9454c13284bc3732f9']
  ];
BEGIN
  FOR i IN 1 .. array_length(v_expected,1) LOOP
    v_fn := v_expected[i][1]; v_eraw := v_expected[i][2]; v_esig := v_expected[i][3];
    SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex'),
           encode(sha256(convert_to(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')|'
                ||pg_get_function_result(p.oid)||'|'||p.proowner::regrole::text||'|'
                ||p.prosecdef::text||'|'||coalesce(array_to_string(p.proconfig,';'),'')||'|'||p.prosrc,'UTF8')),'hex')
      INTO v_raw, v_sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_raw IS NULL THEN RAISE EXCEPTION 'BASELINE_MISSING: %', v_fn; END IF;
    IF v_raw <> v_eraw OR v_sig <> v_esig THEN
      RAISE EXCEPTION 'BASELINE_MISMATCH: % raw=% sig=%', v_fn, v_raw, v_sig;
    END IF;
  END LOOP;
  CREATE TEMP TABLE IF NOT EXISTS e_snap ON COMMIT DROP AS
    SELECT p.oid, encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') AS raw
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public';
  RAISE NOTICE 'E_GUARD_OK: baselines match, 2 functions to rewrite';
END
$E_GUARD$;

CREATE OR REPLACE FUNCTION public.settle_invoices_atomic(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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

  -- ترتيب القفل: عدّاد أرقام الدفع قبل صفوف الفواتير.
  -- مسار الدفع المباشر (_payment_row_and_journal) بيدخل payments أولًا، فـassign_doc_number
  -- بياخد قفل صف العدّاد (PAY) وبعدها بيحدّث الفاتورة. لو قفلنا الفواتير الأول هنا،
  -- الجلستان بتعملوا ABBA بين صف العدّاد وصف الفاتورة ⇒ 40P01.
  -- مقيس: ١٥ جمود في ٣ جولات (٨ جلسات) قبل التغيير، صفر بعده.
  PERFORM 1 FROM public.document_counters dc
   WHERE dc.tenant_id = v_tenant
     AND dc.prefix = 'PAY'
     AND dc.doc_year = extract(year from now())::integer
   FOR UPDATE;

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

  -- ترتيب القفل: عدّاد أرقام الدفع قبل صف الفاتورة (نفس سبب settle_invoices_atomic).
  PERFORM 1 FROM public.document_counters dc
   WHERE dc.tenant_id = v_tenant
     AND dc.prefix = 'PAY'
     AND dc.doc_year = extract(year from now())::integer
   FOR UPDATE;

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

DO $E_POST$
DECLARE
  i int; v_fn text; v_iraw text; v_isig text; v_raw text; v_sig text; v_changed int;
  v_intended text[][] := ARRAY[
    ['settle_invoices_atomic(p_payload jsonb)','edd32a031c3af3d182aab1b1565c57fd943a47b004c62fa6ae2ed65c9d777b49','79e7a04e97c543766d578204b09b2ee53a9d67baaa46ad002de8b8f57229b2ed'],
    ['create_payment_posted(p_payload jsonb)','743b199a789835d5f2d08b9643ab521be3beee59825740a64690500253c38fd5','b83daf8dfe7be90a1db1359cb3e746c93bb34a2062c8c172dc7e718b8dc00a56']
  ];
BEGIN
  FOR i IN 1 .. array_length(v_intended,1) LOOP
    v_fn := v_intended[i][1]; v_iraw := v_intended[i][2]; v_isig := v_intended[i][3];
    SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex'),
           encode(sha256(convert_to(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')|'
                ||pg_get_function_result(p.oid)||'|'||p.proowner::regrole::text||'|'
                ||p.prosecdef::text||'|'||coalesce(array_to_string(p.proconfig,';'),'')||'|'||p.prosrc,'UTF8')),'hex')
      INTO v_raw, v_sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_raw IS DISTINCT FROM v_iraw OR v_sig IS DISTINCT FROM v_isig THEN
      RAISE EXCEPTION 'INTENDED_MISMATCH: % raw=% sig=%', v_fn, v_raw, v_sig;
    END IF;
  END LOOP;
  SELECT count(*) INTO v_changed FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN e_snap s ON s.oid=p.oid
   WHERE n.nspname='public' AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') <> s.raw;
  IF v_changed <> 2 THEN RAISE EXCEPTION 'COLLATERAL_CHANGE: % changed, expected 2', v_changed; END IF;
  RAISE NOTICE 'E_POST_OK: 2 intended, 0 collateral';
END
$E_POST$;

COMMIT;
