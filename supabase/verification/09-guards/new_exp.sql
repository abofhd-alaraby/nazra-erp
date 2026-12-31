CREATE OR REPLACE FUNCTION public.prevent_posted_expense_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('expense', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف مصروف مرحّل محاسبياً.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('expense', NEW.id, NEW.tenant_id) THEN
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
$function$

