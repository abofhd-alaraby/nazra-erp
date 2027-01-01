-- =====================================================================
-- 20261216150000_fix_new_user_custom_role_assignment.sql
-- إصلاح إسناد الدور المخصص عند إنشاء مستخدم جديد
--
-- المشكلة المقاسة على البناء (ens_v18b / ens_c):
--   ١) handle_new_user بيسند للمنضم دور «مشاهد» المخصص، والدور ده **مش موجود**
--      في قاعدة البيانات (موجود في الفيكستشر بس) → custom_role_id = NULL
--      → guard_user_roles_custom_role بيرمي CUSTOM_ROLE_REQUIRED
--      → إنشاء أي مستخدم جديد بيفشل أصلًا.
--   ٢) تريجر on_profile_created_assign_tenant (على profiles) بيدخل صف
--      user_tenants للشركة الافتراضية **قبل** ما handle_new_user يقرأ tid،
--      فمسار «المالك» (إنشاء شركة) ما بيتحققش أبدًا.
--
-- الإصلاح:
--   أ) زرع دور «مشاهد» المخصص (base_role='sales') بصلاحيات عرض دنيا.
--   ب) نقل إسناد الشركة الافتراضية من profiles إلى auth.users باسم
--      zz_auto_assign_default_tenant (بيفير بعد on_auth_user_created أبجديًا)
--      مع حارس: ميعملش حاجة لو المستخدم عنده أي صف شركة.
--      والشركة بتتقرا من raw_user_meta_data->>'tenant_id' (بيانات الدعوة).
--      مفيش دعوة = مفيش صف، ومسار التسجيل بيعمل الشركة. مفيش UUID مدفون.
--   ج) كل مستخدم جديد يطلع على دور مخصص: المالك → «مدير النظام»، المنضم → «مشاهد».
--      والإسناد في دالة واحدة assign_new_user_role عشان تبقى قابلة للاختبار مباشرة.
--   د) لو أي دور مخصص مطلوب مش موجود → خطأ واضح بدل NULL.
--
-- آمن للتشغيل المتكرر: كل خطوة idempotent.
-- =====================================================================
BEGIN;

-- أ) دور «مشاهد» المخصص
INSERT INTO public.custom_roles (name, base_role, description)
SELECT 'مشاهد', 'sales'::public.app_role, 'عرض فقط — الدور الافتراضي للمنضمين الجدد'
WHERE NOT EXISTS (SELECT 1 FROM public.custom_roles WHERE name = 'مشاهد');

INSERT INTO public.role_section_permissions
  (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
SELECT cr.id, v.section, cr.tenant_id, true, false, false, false
  FROM public.custom_roles cr
  CROSS JOIN (VALUES ('dashboard'), ('customers'), ('invoices')) AS v(section)
 WHERE cr.name = 'مشاهد'
ON CONFLICT (role_id, section) DO NOTHING;

-- ج) دالة الإسناد الموحّدة (قابلة للاختبار مباشرة)
CREATE OR REPLACE FUNCTION public.assign_new_user_role(
  p_user_id uuid, p_tenant_id uuid, p_is_owner boolean
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text := CASE WHEN p_is_owner THEN 'مدير النظام' ELSE 'مشاهد' END;
  v_role public.app_role := CASE WHEN p_is_owner THEN 'admin'::public.app_role ELSE 'sales'::public.app_role END;
  v_id uuid;
BEGIN
  IF p_user_id IS NULL OR p_tenant_id IS NULL THEN
    RAISE EXCEPTION 'ASSIGN_INPUT_NULL: user أو tenant فاضي' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO v_id FROM public.custom_roles WHERE name = v_name;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOM_ROLE_MISSING: الدور المخصص «%» مش موجود، فمينفعش أسند للمستخدم دور مخصص', v_name
      USING ERRCODE = '42501';
  END IF;

  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = p_user_id) THEN
    RETURN NULL;   -- المستخدم عنده صف دور بالفعل: مفيش إسناد تاني
  END IF;

  INSERT INTO public.user_roles (user_id, role, tenant_id, custom_role_id)
  VALUES (p_user_id, v_role, p_tenant_id, v_id);
  RETURN v_id;
END;
$function$;

-- ب) نقل إسناد الشركة الافتراضية إلى auth.users بعد handle_new_user
DROP TRIGGER IF EXISTS on_profile_created_assign_tenant ON public.profiles;

CREATE OR REPLACE FUNCTION public.auto_assign_default_tenant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM public.user_tenants WHERE user_id = NEW.id) THEN
    RETURN NEW;   -- عنده شركة بالفعل (مالك أو منضم): مسار handle_new_user محفوظ
  END IF;

  -- الشركة بتيجي من بيانات الدعوة، مش من UUID مدفون في الدالة.
  -- (النسخة الأولى كانت بتحط كل منضم في شركة ثابتة بالـUUID — يعني كل عميل
  --  جديد على المنصة بيدخل على بيانات شركة تانية. اتشال ٢٨ ديسمبر.)
  v_tenant := nullif(NEW.raw_user_meta_data ->> 'tenant_id', '')::uuid;

  IF v_tenant IS NULL THEN
    -- مفيش دعوة: المستخدم بيتعمل من غير صف شركة، ومسار التسجيل هو اللي بيعمل
    -- شركته ويربطها. التريجر مش بيخمّن شركة.
    RETURN NEW;
  END IF;

  INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default)
  VALUES (NEW.id, v_tenant, 'member', true)
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS zz_auto_assign_default_tenant ON auth.users;
CREATE TRIGGER zz_auto_assign_default_tenant
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.auto_assign_default_tenant();

-- ج) handle_new_user بيستخدم دالة الإسناد
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  tid uuid;
  tname text;
  tslug text;
  created_tenant boolean := false;
  v_owner boolean;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;

  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
    created_tenant := true;
  END IF;

  v_owner := created_tenant OR EXISTS (
    SELECT 1 FROM public.user_tenants ut
     WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
  );

  PERFORM public.assign_new_user_role(NEW.id, tid, v_owner);
  RETURN NEW;
END;
$function$;

-- تقرير الحالة
DO $$
DECLARE
  v_zz int; v_on_created int; v_role int; v_fn int; v_hnu int;
BEGIN
  -- التريجر اللي الملف بيعمله لازم يكون موجود
  SELECT count(*) INTO v_zz FROM pg_trigger
   WHERE tgrelid = 'auth.users'::regclass AND NOT tgisinternal
     AND tgname = 'zz_auto_assign_default_tenant';
  -- تريجر إنشاء المستخدم على السكيمة الحقيقية: موجود على Supabase، وممكن يغيب في
  -- نسخة الـdump اللي فيها auth scaffolding بس. غيابه مبيوقفش الملف — بيتطبع تحذير.
  SELECT count(*) INTO v_on_created FROM pg_trigger
   WHERE tgrelid = 'auth.users'::regclass AND NOT tgisinternal
     AND tgname = 'on_auth_user_created';
  SELECT count(*) INTO v_role FROM public.custom_roles WHERE name = 'مشاهد';
  SELECT count(*) INTO v_fn FROM pg_proc WHERE proname = 'assign_new_user_role';
  SELECT count(*) INTO v_hnu FROM pg_proc WHERE proname = 'handle_new_user';

  RAISE NOTICE 'ASSIGN-FIX zz_trigger=% on_auth_user_created=% viewer_role_rows=% assign_fn=% handle_new_user=%',
    v_zz, v_on_created, v_role, v_fn, v_hnu;

  IF v_zz <> 1 THEN
    RAISE EXCEPTION 'ASSIGN_FIX_TRIGGER_MISSING: تريجر zz_auto_assign_default_tenant مش موجود بعد التطبيق (الموجود %)', v_zz USING ERRCODE = '42501';
  END IF;
  IF v_hnu <> 1 OR v_fn <> 1 THEN
    RAISE EXCEPTION 'ASSIGN_FIX_INCOMPLETE: handle_new_user=% assign_fn=%', v_hnu, v_fn USING ERRCODE = '42501';
  END IF;
  IF v_role <> 1 THEN
    RAISE WARNING 'VIEWER_ROLE_ABSENT: دور «مشاهد» مش موجود بعد الزرع — المنضمين الجدد مش هيتسندوا لدور مخصص.';
  END IF;
  IF v_on_created = 0 THEN
    RAISE WARNING 'ON_AUTH_USER_CREATED_ABSENT: مفيش تريجر on_auth_user_created على auth.users في القاعدة دي — إنشاء المستخدمين مش هيمشي من handle_new_user هنا.';
  END IF;
END $$;

COMMIT;
