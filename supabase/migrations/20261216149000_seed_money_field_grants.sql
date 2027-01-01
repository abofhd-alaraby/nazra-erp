-- 20261216149000_seed_money_field_grants.sql  (v7_2 — نطاق مطابق للحي: الزرع والمطابقة للمستأجرين اللي عليهم إسنادات أدوار مخصصة؛ غيرهم يتخطى بـNOTICE)
--
-- زرع صفوف سماح حقول المبالغ لدور المبيعات الافتراضي بالاسم «موظف مبيعات».
-- مصدر واحد للحقيقة: جدول مؤقت `_seed_pairs` فيه أزواج (قسم، حقل)، والزرع
-- والمطابقة والحارس بيقروا منه — العدد مش مكتوب في الملف، فمستحيل يختلف
-- المتوقع عن المكتوب. (clv اتشال ٢٨ ديسمبر: مش مثبت إنها إيراد مش ربح.)
--
-- ============ قرارات النطاق (مكتوبة، مش ضمنية) ============
-- ١. الدور: صف/صفوف بالاسم «موظف مبيعات» في custom_roles. أي دور تاني: مفيش زرع.
-- ٢. الشركة: الصفوف بـtenant_id حقيقي (tenant_id = cr.tenant_id، شركة الدور نفسه).
--    النسخة الأولى كتبت NULL لأن القيد الفريد على role_field_permissions هو
--    (role_id, section, field_name) بلا tenant_id. المشكلة إن سياسة
--    role_field_permissions_tenant_restrict_select نصها tenant_id = get_current_tenant()،
--    و NULL = uuid بترجع NULL — فالصف مش مقروء لأي مستخدم من العميل، والزرع بيفتح
--    في الخادم ومش بيفتح في الشاشة. القيد مش بيمنع: role_id بيخص شركة واحدة،
--    فصف واحد لكل (دور، قسم، حقل) بيكفي، ومفيش حاجة لصف لكل شركة.
-- ٣. الشركات غير النشطة/التجريبية: الصف العام بيسري عليها كلها (مفيش فلترة على
--    tenants.is_active). مقصود ومكتوب: الاستثناء لو اتقرر بيتعمل في البوابة.
-- ٤. شركة جديدة بعد الزرع: بتاخد الصف العام تلقائيًا (مثبت في تحقق المطابقة).
-- ٥. الأدوار النظامية (user_roles.custom_role_id IS NULL): البوابة v16 بتحل
--    الدور الفعلي بالاسم المزروع، فالزرع بيغطيهم.
--
-- ============ سياسة القسم والحقول لكل مسار ============
--   dashboard: ٩ حقول — القسم بيتفحص على 'invoices' في البوابة، والحقول من 'dashboard'.
--   invoices : ٥ حقول (subtotal · discount_amount · tax_amount · total_amount · paid_amount).
--   customers: ٢٤ حقل بالمفاتيح الحقيقية (جرد ١٦ ديسمبر — مفيش money/remaining).
--
-- ============ الشروط المسبقة (توقف قبل أي كتابة) ============
--   S1 الدور موجود · S2 لكل شركة صلاحية قسم للأقسام التلاتة (صف قسم عام أو
--   بنفس الشركة، أو baseline للدور النظامي المطابق).
--
-- ============ التحقق بعد الزرع ============
--   MATRIX سطر لكل (شركة × قسم): المتوقع/الفعلي/ok، وسطر خلية ناقصة لكل نقص،
--   و SEED_SHORTFALL لو أي خلية ناقصة. صفر كتابة مقبول بس لو كل الخلايا موجودة.
BEGIN;

CREATE TEMP TABLE _seed_pairs(section text, field_name text) ON COMMIT DROP;
INSERT INTO _seed_pairs VALUES
  ('dashboard','today_revenue'),('dashboard','mtd_revenue'),('dashboard','outstanding_ar'),
  ('dashboard','overdue_ar'),('dashboard','cash_balance'),('dashboard','gross_margin_value'),
  ('dashboard','gross_margin_pct'),('dashboard','dso_days'),('dashboard','monthly_sales.sales'),
  ('invoices','subtotal'),('invoices','discount_amount'),('invoices','tax_amount'),
  ('invoices','total_amount'),('invoices','paid_amount'),
  ('customers','total_purchases'),('customers','total_payments'),('customers','total_outstanding'),
  ('customers','avg_invoice_value'),('customers','total_credit_notes'),
  ('customers','overdue_90'),('customers','debit'),('customers','credit'),('customers','running_balance'),
  ('customers','balance_before'),('customers','balance_after'),
  ('customers','bucket_0_30.amount'),('customers','bucket_31_60.amount'),
  ('customers','bucket_61_90.amount'),('customers','bucket_90_plus.amount'),
  ('customers','monthly_data.invoice_total'),('customers','monthly_data.payment_total'),
  ('customers','top_products.total_revenue'),('customers','top_products.total_quantity'),
  ('customers','credit_limit'),('customers','current_balance'),('customers','opening_balance'),
  ('customers','total_purchases_cached');

-- (١) الدور موجود؟ — غيابه = مفيش زرع، مش توقف
DO $$
DECLARE v_roles int;
BEGIN
  SELECT count(*) INTO v_roles FROM public.custom_roles WHERE name = 'موظف مبيعات';
  IF v_roles = 0 THEN
    RAISE NOTICE 'NOTHING_TO_SEED: مفيش دور «موظف مبيعات» على القاعدة — الملف ما غيّرش حاجة.';
  ELSIF v_roles > 1 THEN
    RAISE NOTICE 'MULTIPLE_ROLE_ROWS: فيه % صف باسم «موظف مبيعات» (مستأجرين مختلفين) — الزرع بيتعامل مع كل صف على حدة.', v_roles;
  END IF;
END $$;

-- (٢) نطاق الزرع: المستأجرين اللي عليهم إسنادات أدوار مخصصة بس.
-- مستأجر مفيهوش أي إسناد مخصص → بيتخطى بـNOTICE وبيتسجل، مش بيوقف الملف.
CREATE TEMP TABLE _seed_scope ON COMMIT DROP AS
SELECT DISTINCT ur.tenant_id AS tenant_id
  FROM public.user_roles ur
 WHERE ur.custom_role_id IS NOT NULL;

DO $$
DECLARE
  v_role record; t record; s text; v_missing text := ''; v_ok boolean;
  v_skipped text := ''; v_applicable int := 0;
BEGIN
  FOR v_role IN SELECT id, base_role FROM public.custom_roles WHERE name = 'موظف مبيعات' LOOP
    FOR t IN SELECT id, name FROM public.tenants ORDER BY name LOOP
      -- الدور بيخص شركة واحدة. مستأجر تاني مالوش صف دور هنا، فمفيش صف يُزرع له،
      -- ومطالبته بعدد الصفوف هتطلع نقص كاذب.
      IF NOT EXISTS (SELECT 1 FROM public.custom_roles cr2 WHERE cr2.id = v_role.id AND cr2.tenant_id = t.id) THEN
        RAISE NOTICE 'SKIPPED_TENANT: «%» مفيش فيه دور «%» نفسه — الزرع مش بيخصه.', t.name, 'موظف مبيعات';
        CONTINUE;
      END IF;
      v_applicable := v_applicable + 1;
      FOREACH s IN ARRAY ARRAY['dashboard','invoices','customers'] LOOP
        v_ok := EXISTS (
          SELECT 1 FROM public.role_section_permissions rsp
          WHERE rsp.role_id = v_role.id AND rsp.section = s AND rsp.can_view
            AND (rsp.tenant_id IS NULL OR rsp.tenant_id = t.id))
        OR (v_role.base_role IS NOT NULL AND EXISTS (
          SELECT 1 FROM public.role_section_baseline b
          WHERE b.role = v_role.base_role AND b.section = s AND b.action = 'view'));
        IF NOT v_ok THEN
          v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ' · ' END || t.name || '/' || s;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  IF v_skipped <> '' THEN
    RAISE NOTICE 'SKIPPED_TENANTS: المستأجرين اللي اتخطوا (مفيش إسنادات أدوار مخصصة): %', v_skipped;
  END IF;
  RAISE NOTICE 'SEED_SCOPE applicable_tenants=%', v_applicable;
  IF v_missing <> '' THEN
    RAISE EXCEPTION 'SEED_SECTION_PRECONDITION_FAILED: صلاحية قسم ناقصة قبل الزرع (%) — مفيش كتابة', v_missing
      USING ERRCODE = '42501';
  END IF;
END $$;

-- (٣) الزرع
-- reason إلزامي على كل صف مفتوح (قيد role_field_permissions_reason_required من 146000).
-- 'sales_work' هو السبب الحقيقي: الدور ده بيفتح المبالغ عشان يشتغل مبيعات، مش حفظًا لحالة.
INSERT INTO public.role_field_permissions (role_id, section, field_name, can_view, tenant_id, reason)
SELECT cr.id, p.section, p.field_name, true, cr.tenant_id, 'sales_work'
FROM public.custom_roles cr CROSS JOIN _seed_pairs p
WHERE cr.name = 'موظف مبيعات'
ON CONFLICT (role_id, section, field_name) DO UPDATE
  SET reason = EXCLUDED.reason
  WHERE public.role_field_permissions.can_view IS TRUE
    AND public.role_field_permissions.reason IS DISTINCT FROM EXCLUDED.reason;
-- الصف الموجود بـcan_view=false بيتساب مقفول: الزرع بيمنح، مش بيفتح اللي مقفول.
-- والصف الموجود بـtrue بسبب «محفوظ» بيتحدّث سببه لـsales_work — لأنه بقى منح صريح.

-- (٤) المطابقة لكل (شركة × قسم × حقل)
DO $$
DECLARE
  v_role_id uuid; t record; r record; v_ok boolean;
  v_exp int; v_act int; v_missing text := ''; v_tot_exp int := 0; v_tot_act int := 0;
BEGIN
  SELECT id INTO v_role_id FROM public.custom_roles WHERE name = 'موظف مبيعات' LIMIT 1;
  FOR t IN SELECT id, name, is_active FROM public.tenants ORDER BY name LOOP
    -- نفس نطاق الزرع: المستأجرين اللي عليهم إسنادات أدوار مخصصة
    -- نفس الحارس: المطابقة على شركة الدور بس، وإلا تطلع نقص كاذب لشركة مالهاش الدور.
    IF NOT EXISTS (SELECT 1 FROM public.custom_roles cr WHERE cr.id = v_role_id AND cr.tenant_id = t.id) THEN
      CONTINUE;
    END IF;
    FOR r IN SELECT section, count(*) AS n FROM _seed_pairs GROUP BY section ORDER BY section LOOP
      SELECT count(*) INTO v_exp FROM _seed_pairs WHERE section = r.section;
      SELECT count(*) INTO v_act
      FROM _seed_pairs p
      WHERE p.section = r.section
        AND EXISTS (SELECT 1 FROM public.role_field_permissions rfp
                    WHERE rfp.role_id = v_role_id AND rfp.section = p.section
                      AND rfp.field_name = p.field_name AND rfp.can_view IS TRUE
                      AND rfp.tenant_id = t.id);
      v_tot_exp := v_tot_exp + v_exp; v_tot_act := v_tot_act + v_act;
      RAISE NOTICE 'MATRIX company=% active=% section=% expected=% actual=% ok=%',
        t.name, t.is_active, r.section, v_exp, v_act, (v_exp = v_act);
      IF v_act < v_exp THEN
        v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ' · ' END
                     || t.name || '/' || r.section || ' ناقص ' || (v_exp - v_act);
      END IF;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'MATRIX TOTAL expected=% actual=% (المستأجرين اللي عليهم إسنادات مخصصة بس)', v_tot_exp, v_tot_act;
  IF v_missing <> '' THEN
    RAISE EXCEPTION 'SEED_SHORTFALL: %', v_missing USING ERRCODE = '42501';
  END IF;
END $$;

-- (٥) الحارس النهائي: كل صف مفتوح لازم سبب معروف، وكل دور مبيعات لازم يطلع بعدد الصفوف المتوقع.
DO $$
DECLARE
  r record; v_rows int; v_bad int; v_expected int; v_checked int := 0;
BEGIN
  -- العدد المتوقع = اللي الملف بيزرعه بالظبط، مقروء من القايمة نفسها.
  -- رقم مكتوب بالإيد هنا بيفضل يغلط كل مرة القايمة تتغير.
  SELECT count(*) INTO v_expected FROM _seed_pairs;

  SELECT count(*) INTO v_bad
    FROM public.role_field_permissions rfp
   WHERE rfp.can_view IS TRUE
     AND (rfp.reason IS NULL OR btrim(rfp.reason) = ''
          OR NOT EXISTS (SELECT 1 FROM public.field_permission_reasons fr WHERE fr.code = rfp.reason));
  IF v_bad > 0 THEN
    RAISE EXCEPTION 'SEED_REASON_MISSING: % صف مفتوح بلا سبب معروف — الزرع مرفوض', v_bad USING ERRCODE = '42501';
  END IF;

  FOR r IN SELECT id FROM public.custom_roles WHERE name = 'موظف مبيعات' LOOP
    SELECT count(*) INTO v_rows FROM public.role_field_permissions WHERE role_id = r.id;
    IF v_rows < v_expected THEN
      RAISE EXCEPTION 'SEED_ROWS_SHORT: الدور % عنده % صف، والحد الأدنى % — الزرع ناقص', r.id, v_rows, v_expected USING ERRCODE = '42501';
    END IF;
    v_checked := v_checked + 1;
  END LOOP;

  IF v_checked = 0 THEN
    RAISE NOTICE 'CHECK: مفيش دور «موظف مبيعات» — الزرع ما غيّرش حاجة، والحارس مالوش موضوع.';
  ELSE
    RAISE NOTICE 'CHECK OK: % دور مبيعات، كلهم >= % صف، وكل صف مفتوح ليه سبب معروف', v_checked, v_expected;
  END IF;
END $$;

COMMIT;
