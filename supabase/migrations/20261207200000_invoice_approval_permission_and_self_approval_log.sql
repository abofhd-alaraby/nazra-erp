-- إصلاح عيبين في سلوك معتمد: الكود بيخالف قرارين مسجلين لمحمد.
--
-- ١) اعتماد الفاتورة صلاحية مستقلة «invoices.approve»، مش شرط دور.
--    المرجع: /memory/knowledge/decisions/nazra-document-rules.md —
--    «Invoice approval is its own per-user permission ("اعتماد الفواتير")… not tied to role.
--     Default: admin + accountant only; locked for sales, storekeeper, HR, viewer.»
--    الكود الحالي في approve_invoice_posted بيشترط admin أو accountant بالدور، فمفيش صلاحية مستقلة
--    تتضاف أو تتشال لمستخدم بعينه — وده بالظبط اللي القرار منعه.
--
-- ٢) الاعتماد الذاتي مسموح، وكل اعتماد ذاتي بيتسجل في سجل النشاط.
--    المرجع: نفس الملف — «Self-approval… allowed (against the rec) — but self-approval must show
--    in the activity log» (15:15)، ومؤكد تاني 2026-12-06 11:28 بعد ما بيلد منع الاعتماد الذاتي.
--
-- ليه ميجريشن جديد ومش تعديل: 20261206115000 متطبق على المنشورة، والميجريشن المتطبق بيتجمّد.
-- كل حاجة هنا CREATE OR REPLACE أو INSERT متكرر بأمان (idempotent). مفيش ALTER TABLE ومفيش مسح بيانات.
--
-- افتراض مبني على أثر التطبيق في ٦ ديسمبر (مش على قراءة كتالوج عملناها في الميجريشن ده):
-- التريجر trg_guard_invoice_self_approval موجود على المنشورة بجسم 20261206115000. الميجريشن
-- مش بيعتمد على وجوده: DROP TRIGGER IF EXISTS قبل CREATE، والدالة بتتعاد كتابتها بالكامل.
--
-- الرول باك: supabase/rollbacks/20261207200000_invoice_approval_permission_and_self_approval_log.rollback.sql
-- (بيرجّع جسم 20261206115000 اللي فيه المنع، وجسم approve_invoice_posted بشرط الدور.)

-- ---------------------------------------------------------------------------
-- ٠) بوابات التبعية: الميجريشن يفشل مقفول لو أي تبعية ناقصة أو فيه محاسب مش ممكن توصله الصلاحية
-- ---------------------------------------------------------------------------
-- القاعدة بتتبنى من الصفر من الميجريشنات، والترتيب هو اللي بيضمن التبعيات. الفشل هنا أرخص
-- بكتير من ميجريشن "بينجح" وبيسيب المحاسبين مقفولين أو بيعمل دالة بصلاحيات افتراضية.
do $dep$
declare
  v_no_role int;
begin
  if to_regprocedure('public.post_invoice_journal(uuid)') is null then
    raise exception 'DEPENDENCY_MISSING: public.post_invoice_journal(uuid) — 20261206116000 مش متطبق';
  end if;

  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'custom_roles'
                    and column_name = 'base_role') then
    raise exception 'DEPENDENCY_MISSING: public.custom_roles.base_role — 20261206102000 مش متطبق';
  end if;

  if not exists (select 1 from public.permission_catalog where key = 'invoices.approve') then
    raise exception 'DEPENDENCY_MISSING: permission_catalog مفيهوش invoices.approve — المنح هيمر بصفر صفوف والمحاسبين هيقفوا مقفولين';
  end if;

  -- الصلاحية المستقلة بتتحل عن طريق user_roles.custom_role_id. مستخدم بدور محاسب وcustom_role_id
  -- فاضي: effective_permission_item بترجع false ليه، والمنح فوق بتبدأ من custom_roles فمش بتوصله.
  -- قبل الميجريشن ده كان بيعتمد من باب has_role(accountant)، فتبديل الفحص لوحده بيقفله — بس بكلام
  -- ملوش أثر في الشاشة. العدّاد هنا بيحوّل ده لفشل واضح بدل قفل صامت لمستخدم بعينه.
  select count(*) into v_no_role
    from public.user_roles
   where role = 'accountant'::public.app_role
     and custom_role_id is null;

  if v_no_role > 0 then
    raise exception 'ACCOUNTANT_WITHOUT_CUSTOM_ROLE: % صف بدور محاسب من غير custom_role_id. الصلاحية المستقلة مش ممكن توصلهم، فتبديل الفحص هيقفلهم. امنحهم دور مخصص من شاشة الصلاحيات قبل التطبيق. القائمة: select user_id, tenant_id from public.user_roles where role = ''accountant'' and custom_role_id is null;', v_no_role;
  end if;
end
$dep$;

-- ---------------------------------------------------------------------------
-- ١) منح «invoices.approve» لروح المحاسب — قبل تبديل الفحص، مش بعده
-- ---------------------------------------------------------------------------
-- effective_permission_item بترجع false لأي حد مش admin إلا لو فيه صف في user_permission_items
-- أو في role_permission_items (عن طريق user_roles.custom_role_id). مفيش أي seed للجدولين في أي
-- ميجريشن، فتبديل الفحص لوحده هيقفل المحاسب — والقرار admin + accountant.
--
-- الشرط بيغطي كمان الحالة اللي الباكفيل في 20261206102000 سابها: كاستم رول من غير base_role
-- ومستخدميه كلهم محاسبين (نفس قاعدة الباكفيل بالحرف، مش تخمين جديد).
-- ON CONFLICT DO NOTHING بيحترم أي اختيار صريح موجود على الدور.
insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
select cr.tenant_id, cr.id, 'invoices.approve', true
  from public.custom_roles cr
 where cr.tenant_id is not null
   and exists (select 1 from public.permission_catalog pc where pc.key = 'invoices.approve')
   and (
        cr.base_role = 'accountant'::public.app_role
        or (cr.base_role is null
            and exists (select 1 from public.user_roles ur
                         where ur.custom_role_id = cr.id
                           and ur.role = 'accountant'::public.app_role)
            and not exists (select 1 from public.user_roles ur
                             where ur.custom_role_id = cr.id
                               and ur.role <> 'accountant'::public.app_role))
       )
on conflict (role_id, item_key) do nothing;

-- ---------------------------------------------------------------------------
-- ٢) الحاجز: الاعتماد الذاتي مسموح + متسجل — في المسارين (UPDATE و INSERT)
-- ---------------------------------------------------------------------------
-- اللي بيتغير عن 20261206115000:
--   * الاعتماد الذاتي مابقاش بيرمي SELF_APPROVAL، بقى بيكتب صف في activity_logs.
--   * التريجر بقى بيغطي INSERT كمان. مسار الإنشاء بيكتب approval_status='draft' من 20261206116000،
--     لكن أي مسار تاني (استيراد، دالة حافة بكلاینت الخدمة، سكربت) بيقدر يدخل فاتورة معتمدة من غير
--     أي UPDATE — وكان ده هيعدّي من غير تسجيل.
-- اللي بيفضل زي ما هو: منع تعديل بيانات الاعتماد لوحدها من غير تغيير الحالة، ومسح بيانات الاعتماد
-- عند الخروج من الاعتماد.
--
-- صف السجل بيتقري من شاشة النشاط: action = 'self_approval'، entity_type = 'invoice' (نفس اللي
-- شاشة الفاتورة بتقرا بيه: useInvoiceDetails بيفلتر على 'invoice')، entity_name = رقم الفاتورة،
-- وuser_id = اللي اعتمد. وnew_values فيه الاسم والمبلغ ووقت الاعتماد و«اتعمدت وقت الإنشاء».
CREATE OR REPLACE FUNCTION public.guard_invoice_self_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status_changed boolean;
  v_meta_changed boolean;
  v_old_approved boolean := false;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- الفاتورة داخلة معتمدة: الاعتماد حصل لحظة الإنشاء، مفيش UPDATE هييجي بعد كده يقول كده
    v_status_changed := (NEW.approval_status IS NOT DISTINCT FROM 'approved');
  ELSIF TG_OP = 'UPDATE' THEN
    v_status_changed := NEW.approval_status IS DISTINCT FROM OLD.approval_status;
    v_meta_changed := (NEW.approved_by IS DISTINCT FROM OLD.approved_by)
                   OR (NEW.approved_at IS DISTINCT FROM OLD.approved_at)
                   OR (NEW.approval_source IS DISTINCT FROM OLD.approval_source);

    -- بيانات الاعتماد لوحدها ممنوعة: مفيش تعديل لـapproved_by من غير تغيير الحالة
    IF NOT v_status_changed AND v_meta_changed THEN
      RAISE EXCEPTION 'APPROVAL_META_LOCKED: لا يمكن تغيير بيانات الاعتماد بدون تغيير حالة الاعتماد'
        USING ERRCODE = '42501';
    END IF;

    v_old_approved := (OLD.approval_status IS NOT DISTINCT FROM 'approved');
  ELSE
    RETURN NEW;
  END IF;

  IF NOT v_status_changed THEN
    RETURN NEW;
  END IF;

  -- الخروج من الاعتماد (رفض أو رجوع لمسودة): بيانات الاعتماد بتتشال
  IF NEW.approval_status IS DISTINCT FROM 'approved' THEN
    IF v_old_approved THEN
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    END IF;
    RETURN NEW;
  END IF;

  -- مفيش مستخدم: مسار خدمي موثوق (service role أو psql أو cron)، مفيش اعتماد ذاتي يتسجل
  IF auth.uid() IS NULL THEN
    NEW.approved_at := COALESCE(NEW.approved_at, now());
    NEW.approval_source := COALESCE(NEW.approval_source, 'manual');
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    NEW.approved_by := auth.uid();
    NEW.approval_source := 'manual';
  ELSE
    NEW.approved_by := COALESCE(NEW.approved_by, auth.uid());
    NEW.approval_source := COALESCE(NEW.approval_source, 'manual');
  END IF;
  NEW.approved_at := COALESCE(NEW.approved_at, now());

  -- اعتماد ذاتي: اللي بيعتمد هو نفسه اللي أنشأ. created_by فاضي = مفيش منشئ مسجل غير اللي بيدخل،
  -- فبيتحسب اعتماد ذاتي كمان — الأفضل صف زيادة في السجل من اعتماد ساكت.
  IF NEW.created_by IS NULL OR NEW.created_by = auth.uid() THEN
    INSERT INTO public.activity_logs (
      tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values
    ) VALUES (
      COALESCE(NEW.tenant_id, public.get_current_tenant()),
      auth.uid(),
      'self_approval',
      'invoice',
      NEW.id::text,
      NEW.invoice_number,
      jsonb_build_object('approval_status',
                         CASE WHEN TG_OP = 'UPDATE' THEN OLD.approval_status ELSE NULL END),
      jsonb_build_object(
        'self_approval', true,
        'at_creation', (TG_OP = 'INSERT'),
        'invoice_number', NEW.invoice_number,
        'total_amount', NEW.total_amount,
        'approval_status', 'approved',
        'approved_by', auth.uid(),
        'approved_by_name', (SELECT p.full_name FROM public.profiles p WHERE p.id = auth.uid()),
        'approved_at', NEW.approved_at
      )
    );
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_invoice_self_approval ON public.invoices;
CREATE TRIGGER trg_guard_invoice_self_approval
  BEFORE INSERT OR UPDATE OF approval_status, approved_by, approved_at, approval_source ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION guard_invoice_self_approval();

-- ---------------------------------------------------------------------------
-- ٣) approve_invoice_posted: الصلاحية المستقلة بدل شرط الدور
-- ---------------------------------------------------------------------------
-- الجسم منقول من 20261206116000 (v7) والتغيير الوحيد هو الفحص: has_role(admin) OR has_role(accountant)
-- بقى check_permission_item('invoices.approve').
-- admin بيمر تلقائيًا (effective_permission_item بترجع true للأدمن)، والمحاسب بيمر بصف المنح فوق،
-- وأي مستخدم تاني بياخدها بصف في user_permission_items. sales/storekeeper/hr/viewer من غير صف
-- = مقفولين، وده نص القرار.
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
    IF NOT public.check_permission_item('invoices.approve') THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;

  -- حارس الحالة (v6): المسموح draft أو pending.
  --   * 'approved' اتعالج فوق بـALREADY_APPROVED (قبل الحارس ده).
  --   * NULL مرفوض صريح: الـNOT IN مع NULL بترجّع NULL فبتعدّي — فالفحص على NULL قبله.
  --   * المسودة (draft) بتتعمد من غير خطوة تقديم؛ عشان كده الاعتماد بيملّي submitted_at لو NULL.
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

-- ---------------------------------------------------------------------------
-- ٤) الصلاحيات على الدالتين (حارس FIX-051)
-- ---------------------------------------------------------------------------
-- CREATE OR REPLACE بيحافظ على الصلاحيات لو الدالة موجودة، لكن لو الدالة اتعملت هنا لأول مرة
-- (قاعدة مبنية من الصفر) بتاخد pg_default_acl، و20261204270000 بتمنح anon. والفرع
-- IF auth.uid() IS NOT NULL جوّه approve_invoice_posted بيتخطى فحص المستأجر والصلاحية لما uid فاضي،
-- يعني anon كان يقدر يعتمد أي فاتورة بالـuuid ويترحّل قيدها. الإعداد الصريح ده بيقفل الباب في الحالتين.
revoke all on function public.approve_invoice_posted(uuid) from public, anon;
grant execute on function public.approve_invoice_posted(uuid) to authenticated, service_role;

-- دالة تريجر: مش بتتنادى من بره، ومحتاجة صفر صلاحيات
revoke all on function public.guard_invoice_self_approval() from public, anon, authenticated, service_role;
