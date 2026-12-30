-- 20261229148000_payment_helpers_from_live.sql
-- ============================================================================
-- سبب الملف: `create_payment_posted` (20261229146000) بتنادي دالتين مش موجودين
-- في الريبو: `_assert_cash_register` و`_payment_row_and_journal`. الاتنين موجودين
-- على المنشورة. من غيرهم أي دفعة نقدية بترمي 42883 على بناء نضيف.
--
-- الجسمين مسحوبين من الكتالوج الحيّ بالحرف (2026-12-29) والبصمات متطابقة:
--   _assert_cash_register(uuid,uuid)                · 601 حرف  · md5 02c0cfbc3344931326ada1a678f92010
--   _payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) · 2331 حرف · md5 7ac98fbfdf4616b1d73f096ba3724c56
-- الاتنين SECURITY DEFINER · search_path=public · EXECUTE لـpostgres بس على الحيّة
-- (بيتنادوا من داخل دالة definer تانية، فمش محتاجين منحة للعميل).
--
-- ملاحظة مقاسة ومهمة: `_payment_row_and_journal` بتبني القيد بأكواد حساب حرفية
-- CASH / BANK / AR، ودليل الحسابات المزروع أرقامه رقمية (1110/1120/1130) وخريطة
-- الترحيل فيها مفاتيح INVENTORY/VAT_RECEIVABLE/… من غير CASH/BANK/AR. يعني القيد
-- هيفشل بـ«لم يتم العثور على الحساب» على قاعدة مزروعة. ده بند مستقل، والدالة
-- نفسها اتحوّلت بالحرف زي ما هي على الحيّة.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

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

do $probe$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                  where n.nspname='public' and p.proname in ('_assert_cash_register','_payment_row_and_journal')
                  group by 1 having count(*)=2) then
    raise exception 'PAYMENT_HELPERS_PROBE: الدالتين مش موجودين';
  end if;
  raise notice 'payment helpers: _assert_cash_register + _payment_row_and_journal موجودين';
end $probe$;
