-- قرار محمد: المنشئ يقدر يعتمد فاتورته، بشرط إن كل اعتماد ذاتي يتسجل في سجل النشاط.
-- الباقي زي ما هو: تعديل بيانات الاعتماد لوحدها مرفوض، والقيد المؤجل شغال.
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

  IF NOT v_status_changed AND v_meta_changed THEN
    RAISE EXCEPTION 'APPROVAL_META_LOCKED: لا يمكن تغيير بيانات الاعتماد بدون تغيير حالة الاعتماد'
      USING ERRCODE = '42501';
  END IF;

  IF NOT v_status_changed THEN
    RETURN NEW;
  END IF;

  IF NEW.approval_status = 'approved' THEN
    IF auth.uid() IS NULL THEN
      NEW.approved_at := COALESCE(NEW.approved_at, now());
      NEW.approval_source := COALESCE(NEW.approval_source, 'manual');
      RETURN NEW;
    END IF;

    NEW.approved_by := auth.uid();
    NEW.approved_at := COALESCE(NEW.approved_at, now());
    NEW.approval_source := 'manual';

    -- اعتماد ذاتي مسموح، لكن لازم يتسجل: مين، إمتى، أنهي فاتورة
    IF NEW.created_by IS NOT NULL AND NEW.created_by = auth.uid() THEN
      INSERT INTO public.activity_logs (user_id, action, entity_type, entity_id, entity_name, old_values, new_values, tenant_id)
      VALUES (
        auth.uid(), 'self_approval', 'invoices', NEW.id, NEW.invoice_number,
        jsonb_build_object('approval_status', OLD.approval_status),
        jsonb_build_object('self_approval', true, 'approval_status', 'approved',
                           'invoice_number', NEW.invoice_number, 'total_amount', NEW.total_amount,
                           'approved_by', auth.uid(), 'approved_at', NEW.approved_at),
        NEW.tenant_id
      );
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.approval_status = 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  END IF;
  RETURN NEW;
END;
$function$;
