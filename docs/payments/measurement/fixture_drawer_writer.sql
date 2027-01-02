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
$function$

;
drop trigger if exists trg_sync_payment_cash_movement on public.payments;
create trigger trg_sync_payment_cash_movement after insert or delete on public.payments for each row execute function public.sync_payment_cash_movement();
