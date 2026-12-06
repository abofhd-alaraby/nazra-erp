-- رجوع: الحاجز يرجع لنسخة 20261206113000 (UPDATE OF approval_status بس، من غير تقفيل بيانات الاعتماد)
CREATE OR REPLACE FUNCTION public.guard_invoice_self_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP <> 'UPDATE' THEN
    RETURN NEW;
  END IF;
  IF NEW.approval_status IS NOT DISTINCT FROM OLD.approval_status THEN
    RETURN NEW;
  END IF;
  IF NEW.approval_status <> 'approved' THEN
    RETURN NEW;
  END IF;
  NEW.approval_source := 'manual';
  IF auth.uid() IS NOT NULL
     AND NEW.created_by IS NOT NULL
     AND NEW.created_by = auth.uid()
     AND NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'SELF_APPROVAL: لا يمكنك اعتماد فاتورة أنشأتها بنفسك'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_invoice_self_approval ON public.invoices;
CREATE TRIGGER trg_guard_invoice_self_approval
  BEFORE UPDATE OF approval_status ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION guard_invoice_self_approval();
