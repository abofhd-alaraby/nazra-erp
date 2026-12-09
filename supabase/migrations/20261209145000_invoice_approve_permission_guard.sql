-- 20261209145000_invoice_approve_permission_guard.sql | sha256 of lines 2..N = 8d60e8cd7834294ed49a298de6a66d8f01f75da2e7ad08485c220944649d08ec
--
-- الغرض: أي محاولة تخلي invoices.approval_status = 'approved' — عند التحديث أو عند الإدخال —
-- بتترفض برسالة APPROVAL_PERMISSION_REQUIRED إلا لو المستدعي عنده بند الصلاحية invoices.approve.
-- التريجر بيشتغل على نفس المسار اللي الـedge بيكتب بيه (عميل المستخدم)، فالأدمن والمحاسب بيفضلوا شغالين.
-- ومعاه تصفير البند لأربعة أدوار: موظف مبيعات · أمين مخزن · موارد بشرية · مشاهد.
-- متقاس على نسخة محلية من المنشورة. مش منفّذ على المنشورة.
--
BEGIN;

CREATE OR REPLACE FUNCTION public.require_invoice_approve_permission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' AND OLD.approval_status IS NOT DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'APPROVAL_PERMISSION_REQUIRED: اعتماد فاتورة بلا هوية مستخدم مرفوض'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.check_permission_item('invoices.approve') THEN
    RAISE EXCEPTION 'APPROVAL_PERMISSION_REQUIRED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END
$function$;

REVOKE ALL ON FUNCTION public.require_invoice_approve_permission() FROM PUBLIC;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_require_invoice_approve_permission_ins' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE 'CREATE TRIGGER trg_require_invoice_approve_permission_ins BEFORE INSERT ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.require_invoice_approve_permission()';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_require_invoice_approve_permission_upd' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE 'CREATE TRIGGER trg_require_invoice_approve_permission_upd BEFORE UPDATE OF approval_status ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.require_invoice_approve_permission()';
  END IF;
END $$;

UPDATE public.role_permission_items rpi
   SET allowed = false
  FROM public.custom_roles cr
 WHERE cr.id = rpi.role_id
   AND rpi.item_key = 'invoices.approve'
   AND cr.name IN ('موظف مبيعات', 'أمين مخزن', 'موارد بشرية', 'مشاهد');

COMMIT;
