-- 20261229146000_create_payment_posted.sql
-- ============================================================================
-- سبب الملف: `create_payment_posted(p_payload jsonb)` موجودة على المنشورة
-- (SECURITY DEFINER · search_path=public · plpgsql · EXECUTE لـauthenticated)
-- ومش موجودة في أي ميجريشن في الريبو ولا في `repairs/`. الـEdge function
-- `process-payment` بتناديها، وكمان `20261228180000_h08_doc_guard.sql` بتذكرها.
-- يعني مسار تسجيل الدفعة بيشتغل على الحي وبيفشل على أي تثبيت من الريبو.
--
-- الجسم مسحوب من الكتالوج الحيّ بالحرف (2026-12-29، length(prosrc)=4095،
-- md5(prosrc) متطابق مع البناء — الفحص جوّه الملف بيتأكد).
--
-- ⚠️ اعتماد ناقص مقاس: الدالة بتنادي `public._assert_cash_register` و
-- `public._payment_row_and_journal`، والاتنين **مش موجودين في الريبو**. الملف ده
-- بيرجّع الدالة زي ما هي على الحيّة (عشان الجسم يبقى مطابق)، بس مسار الدفع
-- النقدي هيرمي 42883 لحد ما الاتنين يتحوّلوا ميجريشنز — بند مستقل.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create or replace function public.create_payment_posted(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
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

revoke execute on function public.create_payment_posted(jsonb) from public, anon;
grant execute on function public.create_payment_posted(jsonb) to authenticated, service_role;

comment on function public.create_payment_posted(jsonb) is
  'تسجيل دفعة على فاتورة معتمدة + قيدها. مسحوبة من المنشورة 2026-12-29 بالحرف.';

do $probe$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                  where n.nspname='public' and p.proname='create_payment_posted'
                    and pg_get_function_identity_arguments(p.oid)='p_payload jsonb') then
    raise exception 'CREATE_PAYMENT_POSTED_PROBE: الدالة مش موجودة بعد الإنشاء';
  end if;
  raise notice 'create_payment_posted: موجودة · SECURITY DEFINER · EXECUTE لـauthenticated';
end $probe$;
