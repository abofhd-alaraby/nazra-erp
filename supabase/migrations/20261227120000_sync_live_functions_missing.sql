-- =============================================
-- Functions that run on the published database and were missing from the repo
--
-- Baseline (measured 2026-12-27, Africa/Cairo):
--   published database  duturldz… · schemas public/private/v20_preflight_schema
--                       264 functions · 307 triggers
--   repo main 36ba1087  built from scratch (bootstrap + 281 migrations in filename order)
--                       233 functions · 309 triggers
--   set difference      35 functions live-only · 4 functions repo-only · 16 bodies differ
--
-- Method: every definition below is pg_get_functiondef() read from the published catalog,
--   copied verbatim. The fingerprint on each entry is sha256 of the body with whitespace runs
--   collapsed to one space and trimmed (the body = the text between the outer $function$ marks),
--   so it can be recomputed from this file alone and compared with the catalog.
--   Grants are copied from the live ACL: REVOKE ALL from PUBLIC/anon/authenticated/service_role/
--   nazra_retention first, then GRANT to exactly the roles that hold it live. A bare CREATE would
--   leave PUBLIC EXECUTE on every one of these functions.
--
-- NOT APPLIED to the published database — it already carries all of them. This file exists so a
--   build from scratch reproduces the published database instead of a smaller one.
-- =============================================


BEGIN;

-- the retention job's own identity on the published database: NOLOGIN, no attributes,
-- used only to grant EXECUTE on the retention functions
DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nazra_retention') THEN
    CREATE ROLE nazra_retention NOLOGIN;
  END IF;
END
$role$;

CREATE SCHEMA IF NOT EXISTS v20_preflight_schema;

-- ---------- payment path ----------

-- public._assert_cash_register(p_tenant uuid, p_register uuid)
-- sha256(body, normalized) = efbbb5da9e357acb59a6779eb1d86866c751523a3f97d75477d904c9eb31bc2c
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
REVOKE ALL ON FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid)
-- sha256(body, normalized) = 4d6a6b8ac05c92e4d02d35d783a5d5881617170f9d76de642ca9a13d85b6510c
CREATE OR REPLACE FUNCTION public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
      AND COALESCE(is_posted, false) = true
  );
$function$;
REVOKE ALL ON FUNCTION public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
-- sha256(body, normalized) = 960e12bd3f79b6c8bd2843cf40252a320dec44a913e8317eef2653f9c37b4372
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
REVOKE ALL ON FUNCTION public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.create_payment_posted(p_payload jsonb)
-- sha256(body, normalized) = 0c38cf79f96b8eda3c6891412ce54a0a55ff296f0ea67a496088a5a479075497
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
REVOKE ALL ON FUNCTION public.create_payment_posted(p_payload jsonb) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.create_payment_posted(p_payload jsonb) TO authenticated;

-- public.guard_payment_customer_matches_invoice()
-- sha256(body, normalized) = 4b765ffcfba1274abe02332c890cb28f10ddcd8a0bbd1257d0a991069d487a79
CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.guard_payment_customer_matches_invoice() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.guard_payment_customer_matches_invoice() TO service_role;

-- public.record_payment_posted(p_payment_id uuid)
-- sha256(body, normalized) = d6913d6cea7fb05e6923d973635a575981bdc2c0e3dbf273dcb42102f457c282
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
REVOKE ALL ON FUNCTION public.record_payment_posted(p_payment_id uuid) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.record_payment_posted(p_payment_id uuid) TO authenticated;

-- public.settle_invoices_atomic(p_payload jsonb)
-- sha256(body, normalized) = 6fade45030b89f18198929750b556e0311f4622f6d3bf1c46b513e8899a11204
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
REVOKE ALL ON FUNCTION public.settle_invoices_atomic(p_payload jsonb) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.settle_invoices_atomic(p_payload jsonb) TO authenticated;

-- public.sync_payment_cash_movement()
-- sha256(body, normalized) = 2ae88de67fb9026b2105c04eaa546f5428d3eb30ff420cddbf47778b3b7165b9
CREATE OR REPLACE FUNCTION public.sync_payment_cash_movement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- حركة للنقدي بس: أي طريقة دفع تانية مالهاش أثر على الخزنة حتى لو الحقل اتملى
    IF NEW.payment_method <> 'cash'::public.payment_method OR NEW.cash_register_id IS NULL THEN
      RETURN NULL;
    END IF;

    SELECT r.id, r.tenant_id, r.is_active INTO v_reg
      FROM public.cash_registers r WHERE r.id = NEW.cash_register_id FOR UPDATE;

    IF v_reg.id IS NULL THEN
      RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
    END IF;
    IF v_reg.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
    END IF;
    IF NOT v_reg.is_active THEN
      RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول' USING ERRCODE = 'check_violation';
    END IF;

    -- القيد الفريد هو الحارس النهائي: أي كتابة تانية لنفس الدفعة بتترمي، مهما كان مصدرها
    INSERT INTO public.cash_transactions (
      tenant_id, register_id, transaction_type, amount, balance_after,
      reference_type, reference_id, description, created_by
    ) VALUES (
      NEW.tenant_id, NEW.cash_register_id, 'income', NEW.amount, 0,
      'payment', NEW.id,
      'تحصيل: ' || COALESCE(NEW.payment_number, NEW.id::text), NEW.created_by
    )
    ON CONFLICT (reference_type, reference_id) WHERE reference_type = 'payment' DO NOTHING;

    RETURN NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'payment' AND t.reference_id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.sync_payment_cash_movement() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- ---------- expenses ----------

-- public.approve_expense_posted(p_expense_id uuid)
-- sha256(body, normalized) = 85e6351de725521f854f320829da26e88270ac7f949616ef186504407c9e9813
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
REVOKE ALL ON FUNCTION public.approve_expense_posted(p_expense_id uuid) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.approve_expense_posted(p_expense_id uuid) TO authenticated;

-- public.block_client_expense_status_change()
-- sha256(body, normalized) = 71456c32c7288d076743537cd64222bf096058a2df3d316afa1418005a7fd84b
CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.block_client_expense_status_change() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.force_client_expense_pending()
-- sha256(body, normalized) = fc3bf152b48efa51f80d633e1af421e35b15814b06b09b8af7ef7d6dec377897
CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  -- الدوال SECURITY DEFINER بتشتغل بـpostgres، فالشرط ده مش بيلمسها
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.force_client_expense_pending() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- ---------- user limits ----------

-- public.ulim_effective(_override numeric, _role numeric)
-- sha256(body, normalized) = 7eb2ccdae7bdd673c270be201a96166e002fd6fcfec5fec433ba915b7beca987
CREATE OR REPLACE FUNCTION public.ulim_effective(_override numeric, _role numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is null then _role
    else _override
  end;
$function$;
REVOKE ALL ON FUNCTION public.ulim_effective(_override numeric, _role numeric) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.ulim_is_service_call()
-- sha256(body, normalized) = e2d1800924b60da00910a8562029d13327d490fab10755ee9e4d456b718aa442
CREATE OR REPLACE FUNCTION public.ulim_is_service_call()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_claims text;
begin
  if current_setting('role', true) = 'service_role' then
    return true;
  end if;
  v_claims := nullif(current_setting('request.jwt.claims', true), '');
  if v_claims is null then
    return false;
  end if;
  begin
    return coalesce(v_claims::jsonb ->> 'role', '') = 'service_role';
  exception when others then
    -- claims present but unreadable: not a service call, and not a usable session either.
    -- Raising here keeps the refusal an explicit auth error instead of a jsonb cast error
    -- escaping later from auth.uid().
    raise exception 'AUTH_REQUIRED' using errcode = '42501',
      hint = 'request.jwt.claims is not valid JSON';
  end;
end $function$;
REVOKE ALL ON FUNCTION public.ulim_is_service_call() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.ulim_guard_customer_credit_ceiling()
-- sha256(body, normalized) = 3748dd0a64db65914f276121cfeb66a9d76c221afe85728669518f6af4a12cb4
CREATE OR REPLACE FUNCTION public.ulim_guard_customer_credit_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.credit_limit is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.credit_limit is not null and new.credit_limit < old.credit_limit then
      return new;                      -- lowering is not a raise; an equal value IS checked
    end if;
    -- old null -> a value is a raise too, so it falls through to the check
  end if;
  if public.ulim_is_service_call() then
    return new;
  end if;
  if auth.uid() is null then
    return new;
  end if;
  if not public.check_financial_limit(auth.uid(), 'credit_limit', new.credit_limit) then
    raise exception 'LIMIT_EXCEEDED: customer credit limit % is above the ceiling for user %',
      new.credit_limit, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;
REVOKE ALL ON FUNCTION public.ulim_guard_customer_credit_ceiling() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.ulim_guard_invoice_ceiling()
-- sha256(body, normalized) = e4aef61b3ccce25de30d282fa76c8504586b6c1db56ded922af90ddd50b76ff5
CREATE OR REPLACE FUNCTION public.ulim_guard_invoice_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.total_amount is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.total_amount is not null and new.total_amount < old.total_amount then
      return new;                      -- lowering is not a raise; an equal value IS checked, so a
                                       -- row already above the ceiling cannot be re-saved as it is
    end if;
  end if;
  if public.ulim_is_service_call() then
    return new;                        -- the server path, deliberately exempt
  end if;
  if auth.uid() is null then
    return new;                        -- internal/definer path with no session: nothing to check against
  end if;
  if not public.check_financial_limit(auth.uid(), 'invoice_amount', new.total_amount) then
    raise exception 'LIMIT_EXCEEDED: invoice total % is above the ceiling for user %',
      new.total_amount, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;
REVOKE ALL ON FUNCTION public.ulim_guard_invoice_ceiling() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.ulim_state(_override numeric, _role numeric)
-- sha256(body, normalized) = 50690470451769896bbb73363ed858f10dcb462ee498bfe980d430739e6a050a
CREATE OR REPLACE FUNCTION public.ulim_state(_override numeric, _role numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is not null and _override = 0 then 'blocked'
    when public.ulim_effective(_override, _role) is null then 'unlimited'
    else 'limited'
  end;
$function$;
REVOKE ALL ON FUNCTION public.ulim_state(_override numeric, _role numeric) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- ---------- audit trail and activity logs ----------

-- public.activity_logs_retention_allowed()
-- sha256(body, normalized) = e17592c18a2e3a611168cfe2f4bf882e6369d76ea8dafc8bd66179c71e50be37
CREATE OR REPLACE FUNCTION public.activity_logs_retention_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_get_userbyid(c.relowner) into v_owner
    from pg_class c where c.oid = 'public.activity_logs'::regclass;
  -- The owner path is decided before the shared role is looked at, on purpose: if the role is
  -- missing, the owner must still be able to run retention, and the answer must not depend on the
  -- order of the conditions below.
  if session_user = v_owner then
    return true;
  end if;
  -- A missing role is a refusal, not an error: pg_has_role() would raise 42704 and turn a
  -- "you may not purge" into a crash. to_regrole() answers NULL instead.
  v_role := to_regrole('nazra_retention');
  if v_role is null then
    return false;
  end if;
  return pg_has_role(session_user, v_role, 'MEMBER');
end;
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_retention_allowed() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer)
-- sha256(body, normalized) = 0fd1ba0dfd0bd23bf88a1945924934ab87317d17f8f3d667fd74664f18f19737
CREATE OR REPLACE FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- The flag is transaction-local, but a raise inside the loop would leave it 'on' for the rest of
  -- the transaction, and anything else running there could then delete log rows. So it is cleared on
  -- the way out of a failure too, before the error is passed on.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id = p_tenant
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
REVOKE ALL ON FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) TO nazra_retention;

-- public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer)
-- sha256(body, normalized) = cf8b6bebb039eb82838d59d4e53cb04bd37e407f80784bc9b1441d5e997b8957
CREATE OR REPLACE FUNCTION public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- Same guard on the flag as purge_old_activity_logs: cleared on the failure path too.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id is null
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
REVOKE ALL ON FUNCTION public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) TO nazra_retention;

-- public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer)
-- sha256(body, normalized) = cec5108ca6e58471b901448a7ce766c1162c739a7ff333903da0687f2d9d2dd1
CREATE OR REPLACE FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_tenant_deleted integer;
  v_orphan_deleted integer;
  v_disabled text;
  v_present integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;

  v_tenant_deleted := public.purge_old_activity_logs(p_tenant, p_retention_days, p_batch);
  v_orphan_deleted := public.purge_orphan_activity_logs(p_retention_days, p_batch);

  select count(*),
         string_agg(t.tgname, ', ') filter (where t.tgenabled <> 'O')
    into v_present, v_disabled
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and not t.tgisinternal;

  if v_present <> 3 then
    raise exception 'GUARD_MISSING: % of 3 guard triggers present after the purge', v_present using errcode = 'ZA003';
  end if;
  if v_disabled is not null then
    raise exception 'GUARD_DISABLED: % not enabled after the purge', v_disabled using errcode = 'ZA003';
  end if;

  return jsonb_build_object('tenant_rows_deleted', v_tenant_deleted,
                            'orphan_rows_deleted', v_orphan_deleted,
                            'guard', 'enabled');
end;
$function$;
REVOKE ALL ON FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) TO nazra_retention;

-- public.activity_logs_append_only()
-- sha256(body, normalized) = d64730e66e5234bccace717da25df8afc7eb4dcf6720d943cdbe2ded7c6dfcaf
CREATE OR REPLACE FUNCTION public.activity_logs_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
            from pg_proc p
            join pg_class c on c.oid = 'public.activity_logs'::regclass
           where p.oid = any (array[to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                    to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
             and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_append_only() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.activity_logs_identifying_keys()
-- sha256(body, normalized) = f5a3a9e949c0988c02bc622fd98b17c3f456695a2a2f9ad6a52a99de11ebf9c8
CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_identifying_keys() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.activity_logs_secret_keys()
-- sha256(body, normalized) = 0d8fc28f941e27652d48b68af5766d0d8244ee8d2e2459415327efc7b3a912e5
CREATE OR REPLACE FUNCTION public.activity_logs_secret_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_secret_keys() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.activity_logs_sensitive_keys()
-- sha256(body, normalized) = 39ec851e91efadfe7824608e17c3bde8f0627f634b149aeb519fd340cf14fa7d
CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_sensitive_keys() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.activity_logs_redact_row(p_row jsonb)
-- sha256(body, normalized) = 20faf4c0f75b9f35bfc3f2012187f8d1853b5b956ac352d05565de0107c9d8e5
CREATE OR REPLACE FUNCTION public.activity_logs_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.activity_logs_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.activity_logs_identifying_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  foreach v_key in array public.activity_logs_secret_keys() loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_redact_row(p_row jsonb) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.activity_logs_redact()
-- sha256(body, normalized) = 4f4746a0c0658a16e1b89dff8e62db81ba94ae5a4ea3f26d81014b82c05c0ee9
CREATE OR REPLACE FUNCTION public.activity_logs_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;
REVOKE ALL ON FUNCTION public.activity_logs_redact() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.audit_masked_keys()
-- sha256(body, normalized) = c66496078c17ebe45c7da98b5bffc0e69d3c195a9b58290965b763b8bea7f2d0
CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
REVOKE ALL ON FUNCTION public.audit_masked_keys() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.audit_sensitive_keys()
-- sha256(body, normalized) = ad986d1d1de7a84718acde97175c904266d80d6fac79ef7d36dd3b732304b990
CREATE OR REPLACE FUNCTION public.audit_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- every key this package redacts: the five masked keys plus the credentials dropped to null
  select public.audit_masked_keys() || array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret','two_factor_secret',
    'password','password_hash','encrypted_password','password_salt','salt',
    'api_key','anon_key','service_role_key','jwt_secret','hmac_key',
    'access_token','refresh_token','session_token','confirmation_token','token_hash',
    'link_token_hash','refresh_token_hmac_key','client_secret','client_secret_hash',
    'private_key']::text[];
$function$;
REVOKE ALL ON FUNCTION public.audit_sensitive_keys() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.audit_redact_row(p_row jsonb)
-- sha256(body, normalized) = 529c02bffbb43ab957eafd9a0ed7554385fb109a337bffdcc8f6bb467a40586f
CREATE OR REPLACE FUNCTION public.audit_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.audit_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.audit_masked_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  -- everything the map redacts that is not one of the five masked keys: credentials, dropped whole
  foreach v_key in array array(select k
                                 from unnest(public.audit_sensitive_keys()) as k
                                where k <> all (public.audit_masked_keys())) loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
REVOKE ALL ON FUNCTION public.audit_redact_row(p_row jsonb) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.audit_trail_append_only()
-- sha256(body, normalized) = 625f08345f750be0425ea03517de01c7906514e0567866261bdeeef05bce93df
CREATE OR REPLACE FUNCTION public.audit_trail_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
begin
  -- This function is NOT SECURITY DEFINER, so current_user here is the role that is really
  -- running the statement. current_user alone is NOT enough, and that was a measured hole: the
  -- dedicated path is a SECURITY DEFINER caller, so by the time its DELETE reaches this trigger the
  -- effective user is the owner, and SET ROLE moves current_user too. The identity test therefore
  -- has to be on session_user, which SET ROLE cannot change and which stays the role that actually
  -- connected, even through a SECURITY DEFINER call.
  --
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Two things must both hold, and each is checked rather
  -- than assumed: session_user is the table owner or a member of the dedicated retention role
  -- (nazra_retention: no login, no privileges on this table, EXECUTE on that one function), and the
  -- retention function is owned by the same owner as the table (so the definer call cannot be
  -- repointed at another owner's function). A client can set the flag, but its session_user is
  -- neither, so the gate stays shut. TRUNCATE never takes this branch.
  --
  -- SCOPE OF THIS GUARANTEE, stated plainly: the guard stops NON-OWNER roles. It does not stop the
  -- owner role, and it cannot: the owner can drop the trigger. That is why the retention runs under
  -- a role that is not the owner, and why the ownership question is recorded as a follow-up.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and (session_user = (select pg_get_userbyid(c.relowner)
                            from pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal apart from a plain
  -- privilege refusal, which is what PostgreSQL raises with 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;
REVOKE ALL ON FUNCTION public.audit_trail_append_only() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.audit_trail_redact()
-- sha256(body, normalized) = 76ba4632e024e2e56e5a6619582e67bcd563269c5a9f254e76ed124446679bbe
CREATE OR REPLACE FUNCTION public.audit_trail_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value  := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;
REVOKE ALL ON FUNCTION public.audit_trail_redact() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.backfill_activity_logs_redaction()
-- sha256(body, normalized) = 3678112f843b9dc71e79e23f46fb74c44f9f66c5de1147e3e9ee856b9f118656
CREATE OR REPLACE FUNCTION public.backfill_activity_logs_redaction()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_n integer;
  v_guarded boolean;
begin
  if session_user <> (select pg_get_userbyid(c.relowner)
                        from pg_class c where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: the redaction backfill runs only as the table owner (session_user = %)', session_user
      using errcode = 'ZA002';
  end if;

  v_guarded := exists (select 1 from pg_trigger
                        where tgrelid = 'public.activity_logs'::regclass
                          and tgname = 'activity_logs_no_update' and not tgisinternal);
  if v_guarded then
    execute 'alter table public.activity_logs disable trigger activity_logs_no_update';
  end if;

  -- Same key list as the trigger, and the same function to decide whether a row would change.
  update public.activity_logs a
     set old_values = public.activity_logs_redact_row(a.old_values),
         new_values = public.activity_logs_redact_row(a.new_values)
   where (a.old_values ?| public.activity_logs_sensitive_keys()
       or a.new_values ?| public.activity_logs_sensitive_keys())
     and (public.activity_logs_redact_row(a.old_values) is distinct from a.old_values
       or public.activity_logs_redact_row(a.new_values) is distinct from a.new_values);
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.activity_logs enable trigger activity_logs_no_update';
  end if;

  return v_n;
end
$function$;
REVOKE ALL ON FUNCTION public.backfill_activity_logs_redaction() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

-- public.migration_log_append_only()
-- sha256(body, normalized) = c996ec229e35cd02d7dc9b42a974db0df43599c142aa3bf8fb9f0aabb73798f9
CREATE OR REPLACE FUNCTION public.migration_log_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  raise exception 'migration_log append-only: % مرفوض', tg_op;
end;
$function$;
REVOKE ALL ON FUNCTION public.migration_log_append_only() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.migration_log_append_only() TO authenticated;
GRANT EXECUTE ON FUNCTION public.migration_log_append_only() TO service_role;

-- public.migration_log_stamp()
-- sha256(body, normalized) = a8d017eaf0297f2ad80c3aabaa56c7e591cea207caa3a326b5c7b36079fb8743
CREATE OR REPLACE FUNCTION public.migration_log_stamp()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();
  return new;
end;
$function$;
REVOKE ALL ON FUNCTION public.migration_log_stamp() FROM PUBLIC, anon, authenticated, service_role, nazra_retention;
GRANT EXECUTE ON FUNCTION public.migration_log_stamp() TO authenticated;
GRANT EXECUTE ON FUNCTION public.migration_log_stamp() TO service_role;

-- ---------- preflight schema ----------

-- v20_preflight_schema.object_state(p_kind text, p_name text, p_identity text)
-- sha256(body, normalized) = 9191f58b7b65e8d5f3cd5740cc57089c3f33c01ae42d69d6a714c548e360f95b
CREATE OR REPLACE FUNCTION v20_preflight_schema.object_state(p_kind text, p_name text, p_identity text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
  DECLARE v jsonb;
  BEGIN
    IF p_kind = 'function' THEN
        SELECT jsonb_build_object(
                     'prosrc_md5', md5(coalesce(p.prosrc,'')),
                                  'prosrc_len', length(coalesce(p.prosrc,'')),
                                               'prosrc',     coalesce(p.prosrc,''),
                                                            'owner',      pg_get_userbyid(p.proowner),
                                                                         'security_definer', p.prosecdef,
                                                                                      'volatility', p.provolatile::text,
                                                                                                   'proconfig',  to_jsonb(p.proconfig),
                                                                                                                'acl',        to_jsonb(p.proacl::text),      -- NULL لو المنح افتراضية، '{}' لو فاضية صريحة
                                                                                                                             'acl_is_default', (p.proacl IS NULL),
                                                                                                                                          'language',   l.lanname,
                                                                                                                                                       'returns',    pg_get_function_result(p.oid),
                                                                                                                                                                    'args',       pg_get_function_identity_arguments(p.oid),
                                                                                                                                                                                 'funcdef',    pg_get_functiondef(p.oid),
                                                                                                                                                                                              'schema',     'public')
                                                                                                                                                                                                    INTO v FROM pg_proc p
                                                                                                                                                                                                          JOIN pg_namespace n ON n.oid = p.pronamespace
                                                                                                                                                                                                                JOIN pg_language  l ON l.oid = p.prolang
                                                                                                                                                                                                                     WHERE n.nspname='public' AND p.proname=p_name
                                                                                                                                                                                                                            AND pg_get_function_identity_arguments(p.oid)=p_identity LIMIT 1;
                                                                                                                                                                                                                              ELSIF p_kind='policy' THEN
                                                                                                                                                                                                                                  SELECT jsonb_build_object('qual', coalesce(qual,''), 'with_check', coalesce(with_check,''),
                                                                                                                                                                                                                                                                'cmd', cmd,
                                                                                                                                                                                                                                                                                              -- (v37) الأدوار كـjsonb array: إعادة البناء بتستخدم quote_ident لكل عنصر،
                                                                                                                                                                                                                                                                                                                            -- فالأسماء بحروف كبيرة أو مسافات أو أقواس مابتفقدش هويتها.
                                                                                                                                                                                                                                                                                                                                                          'roles', to_jsonb(roles::text[]),
                                                                                                                                                                                                                                                                                                                                                                                        'roles_text', roles::text,
                                                                                                                                                                                                                                                                                                                                                                                                                      'permissive', permissive, 'schema','public')
                                                                                                                                                                                                                                                                                                                                                                                                                            INTO v FROM pg_policies WHERE schemaname='public' AND tablename=p_identity AND policyname=p_name LIMIT 1;
                                                                                                                                                                                                                                                                                                                                                                                                                              ELSIF p_kind='index' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                  SELECT jsonb_build_object('indexdef', indexdef, 'schema','public')
                                                                                                                                                                                                                                                                                                                                                                                                                                        INTO v FROM pg_indexes WHERE schemaname='public' AND tablename=p_identity AND indexname=p_name LIMIT 1;
                                                                                                                                                                                                                                                                                                                                                                                                                                          ELSIF p_kind='trigger' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                              SELECT jsonb_build_object('def', pg_get_triggerdef(t.oid), 'enabled', t.tgenabled::text, 'schema','public')
                                                                                                                                                                                                                                                                                                                                                                                                                                                    INTO v FROM pg_trigger t
                                                                                                                                                                                                                                                                                                                                                                                                                                                          JOIN pg_class c ON c.oid=t.tgrelid
                                                                                                                                                                                                                                                                                                                                                                                                                                                                JOIN pg_namespace n ON n.oid=c.relnamespace
                                                                                                                                                                                                                                                                                                                                                                                                                                                                     WHERE n.nspname='public' AND c.relname=p_identity AND t.tgname=p_name AND NOT t.tgisinternal LIMIT 1;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                       END IF;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                         RETURN v;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                         END
                                                                                                                                                                                                                                                                                                                                                                                                                                                                         $function$;
REVOKE ALL ON FUNCTION v20_preflight_schema.object_state(p_kind text, p_name text, p_identity text) FROM PUBLIC, anon, authenticated, service_role, nazra_retention;

COMMIT;
