CREATE OR REPLACE FUNCTION public.prevent_posted_journal_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF COALESCE(OLD.is_posted, false) THEN
      RAISE EXCEPTION 'لا يمكن حذف قيد مرحّل. استخدم قيد عكسي بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE: once posted, only the description and the derived totals may change
  IF COALESCE(OLD.is_posted, false) THEN
    IF (NEW.journal_date IS DISTINCT FROM OLD.journal_date)
       OR (NEW.fiscal_period_id IS DISTINCT FROM OLD.fiscal_period_id)
       OR (NEW.source_type IS DISTINCT FROM OLD.source_type)
       OR (NEW.source_id IS DISTINCT FROM OLD.source_id)
       OR (NEW.is_posted IS DISTINCT FROM OLD.is_posted)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل قيد مرحّل. الحقول الحساسة محمية.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;
