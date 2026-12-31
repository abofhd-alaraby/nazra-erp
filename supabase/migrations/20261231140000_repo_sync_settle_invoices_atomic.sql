-- 20261231140000_repo_sync_settle_invoices_atomic.sql
--
-- سبب الملف: مكوّن تسوية الفواتير المتعددة بقى بينادي public.settle_invoices_atomic بدل حلقة
-- إدخال صف لكل فاتورة. الدالة دي موجودة على القاعدة المنشورة ومش موجودة في سلسلة ترحيلات
-- الريبو، زي ما هو حال الدالتين المساعدتين اللي بتستدعيهم. بناء نضيف من الريبو من غير الملف
-- ده بيرمي 42883 على أول تسوية.
--
-- النصوص منقولة بالحرف، مش مكتوبة من جديد:
--   settle_invoices_atomic(p_payload jsonb)
--     · من تصدير الكتالوج المنشور · def_md5 d8f09e5b4ca49fd46010cd4efe86d2b4 · def_len 5387
--   _assert_cash_register(uuid,uuid)
--     · prosrc_md5 02c0cfbc3344931326ada1a678f92010 · prosrc_len 601
--     · def_md5   39cd73a26e83cb536a48d7df8966aa4f · def_len 792
--   _payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid)
--     · prosrc_md5 7ac98fbfdf4616b1d73f096ba3724c56 · prosrc_len 2331
--     · def_md5   7c1a59dca511b9ee5fb942347b676ea3 · def_len 2631
--
-- بصمتان لكل دالة لأن المصدرين بيقيسوا حاجتين مختلفتين: prosrc هو الجسم لوحده،
-- pg_get_functiondef هو التعريف كامل بالترويسة. الاتنين متطابقين فعلًا.
--
-- ملاحظة مقاسة: _payment_row_and_journal بتبني القيد بأكواد CASH / BANK / AR حرفيًا.
-- دليل الحسابات المزروع في الريبو أرقامه رقمية (1110/1120/1130) وخريطة الترحيل مفيهاش
-- المفاتيح دي، فالقيد هيفشل على قاعدة مزروعة من الريبو. ده بند مستقل عن التسوية الذرّية.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.

create or replace function public._assert_cash_register(p_tenant uuid, p_register uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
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

create or replace function public._payment_row_and_journal(
  p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text,
  p_payment_date date, p_reference text, p_notes text, p_register uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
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

revoke execute on function public._assert_cash_register(uuid, uuid) from public, anon, authenticated;
revoke execute on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) from public, anon, authenticated;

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

do $probe$
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public'
         and p.proname in ('settle_invoices_atomic','_assert_cash_register','_payment_row_and_journal')) <> 3 then
    raise exception 'REPO_SYNC_PROBE: الدوال التلاتة مش موجودين';
  end if;
  raise notice 'repo sync: settle_invoices_atomic + المساعدتين موجودين';
end $probe$;
