-- تقفيل ثغرة بيانات الاعتماد: تريجر الحاجز بقى بيغطي approval_status وapproved_by وapproved_at وapproval_source.
-- الفرق بين الأنواع: auth.uid() بيتقرا من توكن المستخدم، وSECURITY DEFINER بيغيّر دور SQL بس مش الـclaims.
-- فـauth.uid() NULL معناها مفيش مستخدم: service role أو psql أو cron أو دالة حافة بكلاینت الخدمة.
-- مستخدم مسجّل بيمر على الحاجز حتى لو نادى دالة SECURITY DEFINER، لأن الـuid بتاعه لسه موجود.

CREATE OR REPLACE FUNCTION public.guard_invoice_self_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status_changed boolean;
  v_meta_changed boolean;
BEGIN
  IF TG_OP <> 'UPDATE' THEN
    RETURN NEW;
  END IF;

  v_status_changed := NEW.approval_status IS DISTINCT FROM OLD.approval_status;
  v_meta_changed := (NEW.approved_by IS DISTINCT FROM OLD.approved_by)
                 OR (NEW.approved_at IS DISTINCT FROM OLD.approved_at)
                 OR (NEW.approval_source IS DISTINCT FROM OLD.approval_source);

  -- بيانات الاعتماد لوحدها ممنوعة: مفيش تعديل لـapproved_by من غير تغيير الحالة
  IF NOT v_status_changed AND v_meta_changed THEN
    RAISE EXCEPTION 'APPROVAL_META_LOCKED: لا يمكن تغيير بيانات الاعتماد بدون تغيير حالة الاعتماد'
      USING ERRCODE = '42501';
  END IF;

  IF NOT v_status_changed THEN
    RETURN NEW;
  END IF;

  IF NEW.approval_status = 'approved' THEN
    -- مفيش مستخدم: مسار خدمي موثوق، بيسجل اللي اتبعت ولو فاضي بنكمل الناقص
    IF auth.uid() IS NULL THEN
      NEW.approved_at := COALESCE(NEW.approved_at, now());
      NEW.approval_source := COALESCE(NEW.approval_source, 'manual');
      RETURN NEW;
    END IF;

    IF NEW.created_by IS NOT NULL
       AND NEW.created_by = auth.uid()
       AND NOT public.is_platform_admin() THEN
      RAISE EXCEPTION 'SELF_APPROVAL: لا يمكنك اعتماد فاتورة أنشأتها بنفسك'
        USING ERRCODE = '42501';
    END IF;

    NEW.approved_by := auth.uid();
    NEW.approved_at := COALESCE(NEW.approved_at, now());
    NEW.approval_source := 'manual';
    RETURN NEW;
  END IF;

  -- الخروج من الاعتماد (رفض أو رجوع لمسودة): بيانات الاعتماد بتتشال
  IF OLD.approval_status = 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_invoice_self_approval ON public.invoices;
CREATE TRIGGER trg_guard_invoice_self_approval
  BEFORE UPDATE OF approval_status, approved_by, approved_at, approval_source ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION guard_invoice_self_approval();
