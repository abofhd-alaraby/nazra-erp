-- 20261210590000_fill_default_custom_role_base_role.sql  (v6_2 — نطاق مطابق للحي: الأدوار tenant-scoped)
--
-- الغرض: ملء base_role للأدوار الخمسة المزروعة:
--   مدير النظام=admin · موظف مبيعات=sales · أمين مخزن=warehouse · محاسب=accountant · موارد بشرية=hr
--
-- ============ تصحيح النطاق (17 ديسمبر) ============
-- النسخة السابقة كانت بتدور على الأدوار بشرط: is_system IS TRUE AND tenant_id IS NULL.
-- على القاعدة الحية الأدوار **tenant-scoped** (tenant_id = المستأجر)، فالحارس كان بيرمي
-- FIX_REJECTED / DEFAULT_ROLE_MISSING مع إن الأدوار موجودة.
-- النسخة دي بتشتغل بالشكلين: صف لكل مستأجر، أو صف عام (tenant_id IS NULL) في بيئات تانية.
--
-- ============ قواعد السلوك ============
--   • صف واحد للاسم داخل نفس المستأجر → يتصنّف.
--   • أكتر من صف للاسم داخل نفس المستأجر وفيهم صف بلا تصنيف → AMBIGUOUS_CUSTOM_ROLE (مفيش اختيار صامت).
--   • صفر صف لمستأجر → SKIPPED_TENANT بـNOTICE، والمستأجر بيتسجل في سطر SKIPPED_TENANTS، والملف بيكمّل.
--   • مفيش أي صف من الخمسة على القاعدة → NOTHING_TO_CLASSIFY بـNOTICE وبلا تغيير.
--   • المحاسب غايب → ACCOUNTANT_ROLE_ABSENT تحذير مش توقف (حالة بيانات مش خطر سكيمة).
--
-- ============ التوقف والرجوع ============
-- الملف معاملة واحدة: أي EXCEPTION = مفيش أي تغيير.
-- الرجوع مش بمحدد النطاق: قبل التشغيل تتسجل قيم base_role الحالية للخمسة (اسم -> قيمة)،
-- والرجوع بيرجّع لكل صف قيمته المسجلة بس. من غير التسجيل ده الرجوع مش مضمون.
--
-- ============ العدادات المطبوعة ============
-- سطر «سجل التصنيف»: مصنّف صح مسبقًا · اتظبط الآن · مستأجرين اتلمسوا · إسنادات محاسب · تعارض role/base_role
-- سطر SKIPPED_TENANTS: أسماء المستأجرين اللي اتخطوا (لو فيه)
-- سطر FIX_ACCEPTED / FIX_ACCEPTED_WITH_BLOCKERS مع عدد موانع الجاهزية

BEGIN;

DO $$
DECLARE
  r record;
  t record;
  v_pre int := 0;
  v_fixed int := 0;
  v_n int;
  v_null int;
  v_wrong int;
  v_wrong_names text := '';
  v_acct_role int;
  v_acct_assign int;
  v_b1 int; v_b1_names text := '';
  v_b2 int; v_b2_names text := '';
  v_b3 int;
  v_mismatch int;
  v_blockers int := 0;
  v_dup int := 0;
  v_dup_names text := '';
  v_skipped text := '';
  v_touched int := 0;
  v_total_rows int;
BEGIN
  -- (٠) إجمالي الصفوف المرشحة
  SELECT count(*) INTO v_total_rows
    FROM public.custom_roles cr
   WHERE cr.name IN ('مدير النظام','موظف مبيعات','أمين مخزن','محاسب','موارد بشرية');
  IF v_total_rows = 0 THEN
    RAISE NOTICE 'NOTHING_TO_CLASSIFY: مفيش أي صف من الخمسة على القاعدة — الملف ما غيّرش حاجة.';
  END IF;

  -- (١) تكرار الاسم داخل نفس المستأجر — توقف بس لو فيه صف بلا تصنيف
  FOR r IN
    SELECT v.role_name AS role_name,
           coalesce(cr.tenant_id, '00000000-0000-0000-0000-000000000000'::uuid) AS scope,
           count(*) AS n,
           count(*) FILTER (WHERE cr.base_role IS NULL) AS n_null
      FROM (VALUES ('مدير النظام'),('موظف مبيعات'),('أمين مخزن'),('محاسب'),('موارد بشرية')) AS v(role_name)
      JOIN public.custom_roles cr ON cr.name = v.role_name
     GROUP BY 1,2
    HAVING count(*) > 1
  LOOP
    IF r.n_null > 0 THEN
      RAISE EXCEPTION 'FIX_REJECTED / AMBIGUOUS_CUSTOM_ROLE: الاسم «%» متكرر % مرة داخل المستأجر % وفيهم % بلا تصنيف — الملف ما بيختارش بينهم',
        r.role_name, r.n, r.scope, r.n_null USING ERRCODE = '42501';
    END IF;
    v_dup := v_dup + 1;
    v_dup_names := v_dup_names || CASE WHEN v_dup_names = '' THEN '' ELSE ' · ' END || r.role_name;
  END LOOP;

  -- (٢) الحالة قبل التشغيل
  SELECT count(*) INTO v_pre
    FROM public.custom_roles cr
    JOIN (VALUES ('مدير النظام','admin'),('موظف مبيعات','sales'),('أمين مخزن','warehouse'),
                 ('محاسب','accountant'),('موارد بشرية','hr')) AS v(role_name, base)
      ON v.role_name = cr.name AND cr.base_role = v.base::public.app_role;

  -- (٣) الملء (idempotent) — كل الصفوف بلا تصنيف، أي مستأجر
  FOR r IN
    SELECT * FROM (VALUES
      ('مدير النظام',   'admin'),
      ('موظف مبيعات',   'sales'),
      ('أمين مخزن',     'warehouse'),
      ('محاسب',         'accountant'),
      ('موارد بشرية',   'hr')
    ) AS v(role_name, base)
  LOOP
    UPDATE public.custom_roles cr
       SET base_role = r.base::public.app_role
     WHERE cr.name = r.role_name
       AND cr.base_role IS NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n > 0 THEN
      RAISE NOTICE 'ملء: % -> % · صفوف = %', r.role_name, r.base, v_n;
    END IF;
    v_fixed := v_fixed + v_n;
  END LOOP;

  -- (٤) كل مستأجر: عنده الأدوار ولا لأ — اللي مفيهوش بيتسجل ويتخطى
  FOR t IN SELECT id, name FROM public.tenants ORDER BY name LOOP
    SELECT count(*) INTO v_n FROM public.custom_roles cr
     WHERE (cr.tenant_id = t.id OR cr.tenant_id IS NULL)
       AND cr.name IN ('مدير النظام','موظف مبيعات','أمين مخزن','محاسب','موارد بشرية');
    IF v_n = 0 THEN
      v_skipped := v_skipped || CASE WHEN v_skipped = '' THEN '' ELSE ' · ' END || t.name;
      RAISE NOTICE 'SKIPPED_TENANT: «%» مفيش عنده أي دور من الخمسة — اتخطى.', t.name;
    ELSE
      v_touched := v_touched + 1;
      RAISE NOTICE 'TENANT_CLASSIFIED: «%» عنده % صف من الخمسة.', t.name, v_n;
    END IF;
  END LOOP;

  -- (٥) قبول: مفيش صف من الخمسة لسه بلا تصنيف
  SELECT count(*) INTO v_null FROM public.custom_roles cr
   WHERE cr.base_role IS NULL
     AND cr.name IN ('مدير النظام','موظف مبيعات','أمين مخزن','محاسب','موارد بشرية');
  IF v_null > 0 THEN
    RAISE EXCEPTION 'FIX_REJECTED / DEFAULT_ROLE_UNCLASSIFIED: % صف من الخمسة لسه بلا تصنيف بعد التشغيل', v_null USING ERRCODE = '42501';
  END IF;

  SELECT count(*), string_agg(cr.name || '=' || cr.base_role::text, ' · ' ORDER BY cr.name)
    INTO v_wrong, v_wrong_names
    FROM public.custom_roles cr
    JOIN (VALUES ('مدير النظام','admin'),('موظف مبيعات','sales'),('أمين مخزن','warehouse'),
                 ('محاسب','accountant'),('موارد بشرية','hr')) AS v(role_name, base)
      ON v.role_name = cr.name
   WHERE cr.base_role IS DISTINCT FROM v.base::public.app_role;
  IF v_wrong > 0 THEN
    RAISE EXCEPTION 'FIX_REJECTED / DEFAULT_ROLE_MISCLASSIFIED: % صف مصنّف بقيمة غير متوقعة (%)', v_wrong, v_wrong_names USING ERRCODE = '42501';
  END IF;

  -- المحاسب: تحذير مش توقف
  SELECT count(*) INTO v_acct_role FROM public.custom_roles cr
   WHERE cr.name = 'محاسب' AND cr.base_role = 'accountant';
  IF v_acct_role = 0 THEN
    RAISE WARNING 'ACCOUNTANT_ROLE_ABSENT: مفيش دور «محاسب» مصنّف على أي مستأجر — ده مش مانع للتصنيف.';
  END IF;

  -- (٦) موانع الجاهزية خارج نطاق الملف — بتطبع وبتعلن، مش بتفشّل الإصلاح
  SELECT count(*), string_agg(cr.name, ' · ' ORDER BY cr.name)
    INTO v_b1, v_b1_names
    FROM public.custom_roles cr
   WHERE cr.base_role IS NULL
     AND cr.name NOT IN ('مدير النظام','موظف مبيعات','أمين مخزن','محاسب','موارد بشرية');

  SELECT count(DISTINCT cr.id), string_agg(DISTINCT cr.name, ' · ')
    INTO v_b2, v_b2_names
    FROM public.custom_roles cr
    JOIN public.user_roles ur ON ur.custom_role_id = cr.id
   WHERE cr.base_role IS NULL;

  SELECT count(*) INTO v_b3
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE ur.custom_role_id IS NOT NULL AND cr.id IS NULL;

  SELECT count(*) INTO v_acct_assign
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE COALESCE(cr.base_role, ur.role) = 'accountant';

  SELECT count(*) INTO v_mismatch
    FROM public.user_roles ur
    JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE cr.base_role IS NOT NULL AND ur.role <> cr.base_role;

  v_blockers := (CASE WHEN v_b1 > 0 THEN 1 ELSE 0 END)
              + (CASE WHEN v_b2 > 0 THEN 1 ELSE 0 END)
              + (CASE WHEN v_b3 > 0 THEN 1 ELSE 0 END);

  RAISE NOTICE 'سجل التصنيف — مصنّف صح مسبقًا = % · اتظبط الآن = % · مستأجرين اتلمسوا = % · إسنادات بتتحل لمحاسب = % · تعارض role/base_role = %',
    v_pre, v_fixed, v_touched, v_acct_assign, v_mismatch;
  IF v_skipped <> '' THEN
    RAISE NOTICE 'SKIPPED_TENANTS: المستأجرين اللي اتخطوا (مفيش عندهم الأدوار): %', v_skipped;
  END IF;
  IF v_dup > 0 THEN
    RAISE NOTICE 'DUPLICATE_NAMES_CLASSIFIED: أسماء متكررة كانت مصنّفة بالكامل فاتعدّت: %', v_dup_names;
  END IF;

  IF v_b1 > 0 THEN
    RAISE NOTICE 'B1 أدوار تانية بلا تصنيف = % · الأسماء: %', v_b1, v_b1_names;
  END IF;
  IF v_b2 > 0 THEN
    RAISE NOTICE 'B2 أدوار مخصصة عليها إسنادات ولسه بلا تصنيف = % · الأسماء: %', v_b2, v_b2_names;
  END IF;
  IF v_b3 > 0 THEN
    RAISE NOTICE 'B3 إسنادات بمرجع لدور مش موجود = %', v_b3;
  END IF;

  IF v_blockers > 0 THEN
    RAISE NOTICE 'FIX_ACCEPTED_WITH_BLOCKERS: إصلاح الخمسة اتحفظ · موانع جاهزية = % · NOT READY FOR GATE', v_blockers;
  ELSE
    RAISE NOTICE 'FIX_ACCEPTED: إصلاح الخمسة اتحفظ · مفيش موانع جاهزية';
  END IF;
END $$;

COMMIT;
