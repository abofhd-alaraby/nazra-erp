-- رول باك 20261207200000_invoice_approval_permission_and_self_approval_log
--
-- بيرجّع الحالة اللي كانت على المنشورة قبل الميجريشن ده:
--   ١) الحاجز بجسم 20261206115000 بالحرف (اللي فيه منع الاعتماد الذاتي) — مش جسم 20261206113000.
--   ٢) تريجر trg_guard_invoice_self_approval على UPDATE بس.
--   ٣) approve_invoice_posted بشرط الدور (admin أو accountant) زي 20261206116000.
--   ٤) صفوف المنح اللي الميجريشن ده أضافها لـ«invoices.approve».
--
-- تحذير مقصود: البند ٤ بيمسح كل صف لـ«invoices.approve» على روح محاسب — بما فيهم أي صف
-- إداري عدّل allowed بتاعه بعد الميجريشن. مقبول هنا لأن الرول باك بيرجّع شرط الدور كمان،
-- فمفيش حد بيقف مقفول بعد الرجوع.
--
-- الصلاحيات (revoke/grant) مابتترجعش عمدًا: استرجاع منح anon على approve_invoice_posted
-- هيرجّع ثغرة الاعتماد بدون صلاحية، وده أسوأ من إن الرول باك مايكونش مطابق بايت-بايت.

-- ١ + ٢) الحاجز بجسم 20261206115000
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

-- ٣) approve_invoice_posted بشرط الدور (20261206116000 v7)
CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NOT NULL THEN
    IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
    END IF;
    IF NOT (public.has_role(auth.uid(), 'admin'::public.app_role)
            OR public.has_role(auth.uid(), 'accountant'::public.app_role)) THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج دور مدير النظام أو محاسب'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;

  IF v_inv.approval_status IS NULL OR v_inv.approval_status NOT IN ('draft','pending') THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح draft أو pending', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = COALESCE(auth.uid(), approved_by),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  v_journal := public.post_invoice_journal(_invoice_id);

  RETURN jsonb_build_object('success', true, 'invoice_id', _invoice_id,
                            'journal_id', v_journal, 'new_status', 'approved');
END;
$function$;

-- ٤) صفوف المنح اللي الميجريشن ده أضافها
delete from public.role_permission_items rpi
 using public.custom_roles cr
 where rpi.role_id = cr.id
   and rpi.item_key = 'invoices.approve'
   and (
        cr.base_role = 'accountant'::public.app_role
        or (cr.base_role is null
            and exists (select 1 from public.user_roles ur
                         where ur.custom_role_id = cr.id
                           and ur.role = 'accountant'::public.app_role)
            and not exists (select 1 from public.user_roles ur
                             where ur.custom_role_id = cr.id
                               and ur.role <> 'accountant'::public.app_role))
       );
