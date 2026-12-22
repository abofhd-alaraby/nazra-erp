-- Rollback for 20261209145000_invoice_approve_permission_guard.sql | sha256 of lines 2..N = 46d62758457fd95f8a7fb3b49ea31a8ec3253f197bf42b8c33bf998edd2211c9
--
-- رجوع حزمة require_invoice_approve_permission: يشيل التريجرين والدالة، ويرجّع بند invoices.approve
-- للأربعة أدوار allowed=true زي ما كان على المنشورة قبل الحزمة.
--
BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_require_invoice_approve_permission_ins' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE 'DROP TRIGGER trg_require_invoice_approve_permission_ins ON public.invoices';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_require_invoice_approve_permission_upd' AND tgrelid = 'public.invoices'::regclass) THEN
    EXECUTE 'DROP TRIGGER trg_require_invoice_approve_permission_upd ON public.invoices';
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.require_invoice_approve_permission();

UPDATE public.role_permission_items rpi
   SET allowed = true
  FROM public.custom_roles cr
 WHERE cr.id = rpi.role_id
   AND rpi.item_key = 'invoices.approve'
   AND cr.name IN ('موظف مبيعات', 'أمين مخزن', 'موارد بشرية', 'مشاهد');

COMMIT;
