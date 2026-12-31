-- GUARD-TENANT rollback — يرجّع الحارسين للأصل (بلا تمرير tenant_id).
-- **الرجوع بيرجّع الثغرة.** للطوارئ بس.
begin;

CREATE OR REPLACE FUNCTION public.prevent_approved_invoice_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('invoice', OLD.id) THEN
      RAISE EXCEPTION 'لا يمكن حذف فاتورة لها قيد محاسبي مرحّل. استخدم void_invoice بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE: allow only specific status transitions and benign fields
  IF public._has_posted_journal('invoice', NEW.id) THEN
    -- Allow void path: status -> cancelled (handled by void_invoice RPC) and notes/rejection_reason
    IF (NEW.subtotal IS DISTINCT FROM OLD.subtotal)
       OR (NEW.total_amount IS DISTINCT FROM OLD.total_amount)
       OR (NEW.tax_amount IS DISTINCT FROM OLD.tax_amount)
       OR (NEW.discount_amount IS DISTINCT FROM OLD.discount_amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_number IS DISTINCT FROM OLD.invoice_number)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لفاتورة مرحّلة. استخدم void_invoice ثم أنشئ فاتورة جديدة.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_posted_expense_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('expense', OLD.id) THEN
      RAISE EXCEPTION 'لا يمكن حذف مصروف مرحّل محاسبياً.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('expense', NEW.id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.category_id IS DISTINCT FROM OLD.category_id)
       OR (NEW.expense_date IS DISTINCT FROM OLD.expense_date)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.expense_number IS DISTINCT FROM OLD.expense_number)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لمصروف مرحّل.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

commit;
