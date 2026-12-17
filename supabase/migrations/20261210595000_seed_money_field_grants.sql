-- 20261210595000_seed_money_field_grants.sql  (v7_2 — نطاق مطابق للحي: الزرع والمطابقة للمستأجرين اللي عليهم إسنادات أدوار مخصصة؛ غيرهم يتخطى بـNOTICE)
--
-- زرع صفوف سماح حقول المبالغ لدور المبيعات الافتراضي بالاسم «موظف مبيعات».
-- مصدر واحد للحقيقة: جدول مؤقت `_seed_pairs` فيه الـ٣٨ (قسم، حقل)، والزرع
-- والمطابقة بيقروا منه — فمستحيل يختلف المتوقع عن المكتوب.
--
-- ============ قرارات النطاق (مكتوبة، مش ضمنية) ============
-- ١. الدور: صف/صفوف بالاسم «موظف مبيعات» في custom_roles. أي دور تاني: مفيش زرع.
-- ٢. الشركة: الصفوف **عامة** (tenant_id NULL) لأن القيد الفريد على
--    role_field_permissions هو (role_id, section, field_name) بلا tenant_id —
--    صف لكل شركة بيفشل من تاني شركة (duplicate key، مقاس ١٦ ديسمبر ٠٩:٤٦).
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
  ('customers','avg_invoice_value'),('customers','total_credit_notes'),('customers','clv'),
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
      IF NOT EXISTS (SELECT 1 FROM _seed_scope sc WHERE sc.tenant_id = t.id) THEN
        v_skipped := v_skipped || CASE WHEN v_skipped = '' THEN '' ELSE ' · ' END || t.name;
        RAISE NOTICE 'SKIPPED_TENANT: «%» مفيش عليه إسنادات أدوار مخصصة — الزرع مش بيخصه.', t.name;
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
INSERT INTO public.role_field_permissions (role_id, section, field_name, can_view, tenant_id)
SELECT cr.id, p.section, p.field_name, true, NULL
FROM public.custom_roles cr CROSS JOIN _seed_pairs p
WHERE cr.name = 'موظف مبيعات'
  AND NOT EXISTS (SELECT 1 FROM public.role_field_permissions rfp
                  WHERE rfp.role_id = cr.id AND rfp.section = p.section AND rfp.field_name = p.field_name);

-- (٤) المطابقة لكل (شركة × قسم × حقل)
DO $$
DECLARE
  v_role_id uuid; t record; r record; v_ok boolean;
  v_exp int; v_act int; v_missing text := ''; v_tot_exp int := 0; v_tot_act int := 0;
BEGIN
  SELECT id INTO v_role_id FROM public.custom_roles WHERE name = 'موظف مبيعات' LIMIT 1;
  FOR t IN SELECT id, name, is_active FROM public.tenants ORDER BY name LOOP
    -- نفس نطاق الزرع: المستأجرين اللي عليهم إسنادات أدوار مخصصة
    IF NOT EXISTS (SELECT 1 FROM _seed_scope sc WHERE sc.tenant_id = t.id) THEN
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
                      AND (rfp.tenant_id IS NULL OR rfp.tenant_id = t.id));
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

COMMIT;
