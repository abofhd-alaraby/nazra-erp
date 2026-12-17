-- =====================================================================
-- 20261210630000_convert_system_role_users_to_custom_role.sql
-- تحويل صفوف user_roles النظامية (custom_role_id IS NULL وغير admin)
-- إلى الدور المخصص المطابق لدورها النظامي.
--
-- السبب: effective_section_permission بترجّع false لأي صف بلا custom_role_id
-- غير المدير، فمستخدم على دور نظامي بيفقد الأقسام والمبالغ.
--
-- الخريطة (نفس الخمسة): sales→موظف مبيعات · accountant→محاسب ·
--                        warehouse→أمين مخزن · hr→موارد بشرية · admin→(يُترك كما هو)
--
-- قواعد السلامة:
--   • لو فيه دور نظامي (غير admin) بلا دور مخصص مطابق → توقف قبل أي كتابة.
--   • لو فيه أكثر من دور مخصص بنفس الاسم → توقف (غموض).
--   • عدّاد قبل/بعد لكل دور، وسطر NOTICE لكل تحويل.
--   • في الآخر: تأكيد إنه ما بقاش فيه صف NULL غير admin، وإلا توقف (rollback).
-- آمن للتشغيل المتكرر: التشغيل التاني بيحوّل صفر صفوف.
-- =====================================================================
BEGIN;

CREATE TEMP TABLE _map (role public.app_role PRIMARY KEY, custom_name text NOT NULL) ON COMMIT DROP;
INSERT INTO _map VALUES
  ('sales',     'موظف مبيعات'),
  ('accountant','محاسب'),
  ('warehouse', 'أمين مخزن'),
  ('hr',        'موارد بشرية');

DO $$
DECLARE
  r record;
  v_target uuid;
  v_cnt int;
  v_before int;
  v_after int;
  v_conv int := 0;
  v_total_before int;
  v_total_after int;
BEGIN
  -- ٠) عدّاد البداية
  SELECT count(*) INTO v_total_before
    FROM public.user_roles WHERE custom_role_id IS NULL AND role <> 'admin';
  RAISE NOTICE 'CONVERT before_total=%', v_total_before;

  -- ١) شرط مسبق: كل دور نظامي موجود بلا مخصص لازم يكون له مخصص مطابق
  FOR r IN
    SELECT DISTINCT ur.role
      FROM public.user_roles ur
     WHERE ur.custom_role_id IS NULL AND ur.role <> 'admin'
     ORDER BY 1
  LOOP
    IF NOT EXISTS (SELECT 1 FROM _map m WHERE m.role = r.role) THEN
      RAISE EXCEPTION 'NO_CUSTOM_ROLE_FOR_ROLE: الدور النظامي % مالوش دور مخصص مطابق في الخريطة — التحويل متوقف قبل أي كتابة', r.role
        USING ERRCODE = '42501';
    END IF;

    SELECT count(*) INTO v_cnt FROM public.custom_roles cr
      JOIN _map m ON m.custom_name = cr.name WHERE m.role = r.role;
    IF v_cnt = 0 THEN
      RAISE EXCEPTION 'NO_CUSTOM_ROLE_FOR_ROLE: مفيش دور مخصص باسم «%» للدور النظامي % — التحويل متوقف قبل أي كتابة',
        (SELECT m.custom_name FROM _map m WHERE m.role = r.role), r.role USING ERRCODE = '42501';
    ELSIF v_cnt > 1 THEN
      RAISE EXCEPTION 'AMBIGUOUS_CUSTOM_ROLE: فيه % أدوار مخصصة باسم «%» — التحويل متوقف',
        v_cnt, (SELECT m.custom_name FROM _map m WHERE m.role = r.role) USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.custom_roles cr JOIN _map m ON m.custom_name = cr.name
       WHERE m.role = r.role AND cr.base_role = r.role
    ) THEN
      RAISE EXCEPTION 'CUSTOM_ROLE_BASE_ROLE_MISMATCH: الدور المخصص «%» الـbase_role بتاعه مش % — التحويل متوقف',
        (SELECT m.custom_name FROM _map m WHERE m.role = r.role), r.role USING ERRCODE = '42501';
    END IF;
  END LOOP;

  -- ٢) التحويل
  FOR r IN
    SELECT ur.role, count(*) AS n
      FROM public.user_roles ur
     WHERE ur.custom_role_id IS NULL AND ur.role <> 'admin'
     GROUP BY ur.role ORDER BY 1
  LOOP
    SELECT cr.id INTO v_target FROM public.custom_roles cr
      JOIN _map m ON m.custom_name = cr.name WHERE m.role = r.role;

    UPDATE public.user_roles ur
       SET custom_role_id = v_target
     WHERE ur.custom_role_id IS NULL AND ur.role = r.role;
    GET DIAGNOSTICS v_conv = ROW_COUNT;

    SELECT count(*) INTO v_after
      FROM public.user_roles WHERE role = r.role AND custom_role_id = v_target;
    RAISE NOTICE 'CONVERT role=% custom=% converted=% now_on_custom=%', r.role, (SELECT m.custom_name FROM _map m WHERE m.role = r.role), v_conv, v_after;
  END LOOP;

  -- ٣) عدّاد النهاية + تأكيد
  SELECT count(*) INTO v_total_after
    FROM public.user_roles WHERE custom_role_id IS NULL AND role <> 'admin';
  RAISE NOTICE 'CONVERT after_total=%', v_total_after;

  IF v_total_after <> 0 THEN
    RAISE EXCEPTION 'CONVERT_INCOMPLETE: فضل % صف بلا دور مخصص غير admin', v_total_after USING ERRCODE = '42501';
  END IF;
  IF v_total_before > 0 AND v_total_after > v_total_before THEN
    RAISE EXCEPTION 'CONVERT_REGRESSION: العدد زاد من % لـ %', v_total_before, v_total_after USING ERRCODE = '42501';
  END IF;
END $$;

COMMIT;
