-- 20270102090000_payment_cash_movement_and_guards.sql
-- الهدف: ثلاث كائنات موجودة على القاعدة المنشورة وغايبة عن المستودع، كلها في مسار الدفع:
--   1) sync_payment_cash_movement + trg_sync_payment_cash_movement
--      بدونها: الدفعة النقدية تتسجل وقيدها يتعمل وحركة الخزنة ما تتكتبش والرصيد ما يتحركش.
--   2) nz_payment_requires_approved_invoice + trg_nz_payment_requires_approved_invoice
--   3) guard_payment_customer_matches_invoice + trg_guard_payment_customer_matches_invoice
-- النصوص منسوخة من تعريف القاعدة المنشورة (pg_get_functiondef) كما هي.
-- ملاحظة: الدالة تعتمد على الفهرس الجزئي الفريد uq_cash_tx_payment_ref في ON CONFLICT،
-- فالميجريشن بيعمله IF NOT EXISTS قبل الدالة.

create unique index if not exists uq_cash_tx_payment_ref
  on public.cash_transactions (reference_type, reference_id)
  where reference_type = 'payment';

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

CREATE OR REPLACE FUNCTION public.nz_payment_requires_approved_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_status public.document_status;
  v_approval text;
begin
  select i.status, i.approval_status into v_status, v_approval
  from public.invoices i where i.id = NEW.invoice_id;

  if v_status is null then
    raise exception 'INVOICE_NOT_FOUND: الدفعة على فاتورة مش موجودة' using errcode = 'check_violation';
  end if;

  if not public.is_approved_invoice(v_status, v_approval) then
    raise exception 'INVOICE_NOT_APPROVED: مفيش تحصيل على فاتورة غير معتمدة (الحالة % / %) — اعتمدها الأول',
      coalesce(v_status::text,'<NULL>'), coalesce(v_approval,'<NULL>')
      using errcode = 'check_violation';
  end if;

  return NEW;
end $function$;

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

-- الصلاحيات مطابقة للمنشورة: sync للـpostgres فقط، والحارسان postgres + service_role
revoke all on function public.sync_payment_cash_movement() from public;
revoke all on function public.sync_payment_cash_movement() from anon, authenticated;
revoke all on function public.nz_payment_requires_approved_invoice() from public;
revoke all on function public.nz_payment_requires_approved_invoice() from anon, authenticated;
grant execute on function public.nz_payment_requires_approved_invoice() to service_role;
revoke all on function public.guard_payment_customer_matches_invoice() from public;
revoke all on function public.guard_payment_customer_matches_invoice() from anon, authenticated;
grant execute on function public.guard_payment_customer_matches_invoice() to service_role;

drop trigger if exists trg_sync_payment_cash_movement on public.payments;
create trigger trg_sync_payment_cash_movement
  after insert or delete on public.payments
  for each row execute function public.sync_payment_cash_movement();

drop trigger if exists trg_nz_payment_requires_approved_invoice on public.payments;
create trigger trg_nz_payment_requires_approved_invoice
  before insert on public.payments
  for each row execute function public.nz_payment_requires_approved_invoice();

drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
create trigger trg_guard_payment_customer_matches_invoice
  before insert or update on public.payments
  for each row execute function public.guard_payment_customer_matches_invoice();
