-- ============================================================================
-- W2-D1 · get_dashboard_overview — نطاق الشركة على مساري البنود والمنتجات
-- ----------------------------------------------------------------------------
-- **نطاق الحزمة: نطاق الشركة فقط.** بوابة المال **مش** جزء من الحزمة دي:
-- التعريف اللي بيعرّفها موجود في `20261216151000_invoice_money_rpc_gate.sql:772`
-- و`20261231010000_functions_reconcile_published.sql:789` (فرع المصالحة)، وأنا
-- مش بفتح مالك تاني لنفس الدالة.
-- **الأساس:** `20261228182000_h15_quote_counters.sql:62` — آخر تعريف على main.
-- الفرق: `invoice_items` بقى عليه فلتر شركة صريح، و`products` في الـJOIN بقى
-- عليه شرط شركة، والتعارض بين الشركات بقى استثناء صريح بدل ما يعدّي في الهامش.
-- **تحذير مالك واحد:** لو فرع المصالحة اتدمج، `get_dashboard_overview` بيبقى
-- غلاف حول `_money_impl_get_dashboard_overview()` — وده جسم مش موجود في
-- المستودع، فالإصلاح ده لازم ينتقل للجسم الداخلي وإلا الغلاف هيغطّيه.
-- **بصمة الحزمة (run_tag): `W2-D1@20261231023000`** — موسومة برقم الحزمة نفسها، مش
-- `W2-D1` العام. السبب: أي حزمة W2-D1 تانية في نفس الشجرة (زي `20261231016000` أو نسخة
-- فرع المصالحة) بتستخدم نفس جدول اللقطة؛ بالوسم العام كان الترحيل التاني بيرمي
-- «اللقطة موجودة بالفعل» ⇒ البناء بيفشل عند التركيب. الوسم الخاص بكل حزمة بيخلي كل
-- حزمة تتحقق من لقطتها هي بس، والتراجع بيمسح صفوفه هو بس.
-- تراجع: supabase/rollbacks/20261231023000_w2_d1_dashboard_tenant_scope.rollback.sql
-- ============================================================================
begin;

create table if not exists private.w2d1_definition_snapshot (
  run_tag text not null, object_name text not null, signature text, definition text,
  post_fingerprint text,
  primary key (run_tag, object_name));

-- (مراجعة #96، المانع ٢) هوية الهدف: البصمة والاستعادة لازم يكونوا على نفس الدالة.
-- في وضع الغلاف الجسم الداخلي هو اللي بيتكتب، فلو التراجع بصم/رجّع الدالة العامة
-- كان بيقارن هدف بحاجة تانية ويرجّع الغلاف فوق نفسه (الجسم الجديد بيفضل مكانه).
alter table private.w2d1_definition_snapshot
  add column if not exists target_signature text,
  add column if not exists wrapper_signature text;

-- (مراجعة #96، البند ٣/١): اللقطة مابتتكتبش فوق نفسها. إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة = خطأ صريح، مش مسح وإعادة كتابة. المسح (اللي كان هنا) كان بيسمح
-- باستبدال الأساس بتعريف أي حد يعدّله قبل إعادة التطبيق.
do $$
begin
  if exists (select 1 from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000') then
    raise exception 'W2-D1: اللقطة موجودة بالفعل — مش هكتب فوق الأساس';
  end if;
end $$;

-- اللقطة بتتحل **مرة واحدة** لهوية هدف واحدة، والصف بيحمل الهوية دي معاه:
-- definition = تعريف الهدف نفسه (مش الدالة العامة بالضرورة)،
-- target_signature = الهدف اللي البصمة والاستعادة بيشتغلوا عليه،
-- wrapper_signature = بصمة الغلاف العام قبل الحزمة (NULL = مفيش غلاف).
do $resolve$
declare _pub text; _is_wrapper boolean; _target text; _target_def text;
begin
  _pub := pg_get_functiondef('public.get_dashboard_overview()'::regprocedure);
  _is_wrapper := (_pub ~ '_money_impl_get_dashboard_overview');
  if _is_wrapper then
    _target := 'public._money_impl_get_dashboard_overview()';
  else
    _target := 'public.get_dashboard_overview()';
  end if;
  if to_regprocedure(_target) is null then
    raise exception 'W2-D1: هوية الهدف % مش موجودة — مش هخمّن', _target;
  end if;
  _target_def := pg_get_functiondef(to_regprocedure(_target));
  insert into private.w2d1_definition_snapshot
    (run_tag, object_name, signature, definition, target_signature, wrapper_signature)
  values ('W2-D1@20261231023000', 'get_dashboard_overview', _target, _target_def, _target,
          case when _is_wrapper then md5(_pub) else null end);
end $resolve$;

revoke all on private.w2d1_definition_snapshot from public, anon, authenticated;
grant select on private.w2d1_definition_snapshot to service_role;

-- (مراجعة #96، البند ٤) التثبيت واعي بالشكل: في فرع المصالحة الدالة العامة بقت
-- غلاف بوابة مال بينادي public._money_impl_get_dashboard_overview()، والجسم هناك.
-- لو الحزمة كتبت على الغلاف بس، الجسم الداخلي بيفضل بالتعريف القديم وقيود نطاق
-- الشركة تضيع. فبنكتب على **الجسم** اللي فيه الكود فعلًا، والغلاف يفضل زي ما هو.
do $install$
declare _body text; _target text;
begin
  _body := $body$
DECLARE
  v_tenant uuid;
  v_customers bigint;
  v_products bigint;
  v_invoices bigint;
  v_quotations bigint;
  v_current_period bigint;
  v_previous_period bigint;
  v_monthly jsonb;
  v_today_revenue numeric;
  v_mtd_revenue numeric;
  v_outstanding_ar numeric;
  v_overdue_ar numeric;
  v_cash_balance numeric;
  v_pending_approvals bigint;
  v_dso numeric;
  v_credit_sales_90 numeric;
  v_gross_margin_value numeric;
  v_gross_margin_pct numeric;
  v_line_revenue numeric;
  v_suspect int := 0;
  v_basis_rows int := 0;
  v_unknown_cost int := 0;
  v_margin_rows int := 0;
  -- (مراجعة ١٠١، البند ٢) بنود الشهر اللي فواتيرها لسه مش معتمدة: وجودها بيفرّق
  -- «مفيش بنود» عن «فيه بنود بس مش داخلة الحساب لسه».
  v_month_items_unapproved int := 0;
  -- (مراجعة الشريك، البند ٤) الفواتير **الملغية** حالة تالتة، مش «غير معتمدة».
  v_month_items_cancelled int := 0;
  -- (قرار المراجع) بنود الشهر اللي `ii.tenant_id` بتاعتها مش شركة الشركة: الفلتر
  -- بيستبعدها من البسط والمقام، والعدّاد ده بيعلن إن فيه صفوف اتستبعدت — بدل استبعاد صامت.
  v_cross_tenant int := 0;
  -- (مراجعة الشريك، البند ١) «بند شركة تانية» ≠ «بند مستأجره غير مسجّل» ≠ «بند بلا مستأجر».
  -- التلاتة بيتستبعدوا من الحساب، بس السبب مختلف: الأول شركة مسجّلة تانية، والتاني
  -- مرجع مستأجر مش موجود في `public.tenants` أصلًا، والتالت الصف مالوش مستأجر.
  -- خلطهم في عدّاد واحد بيدّي سبب غلط، فكل واحد ليه عدّاده.
  v_cross_tenant_unregistered int := 0;
  v_cross_tenant_unassigned int := 0;
  -- (مراجعة الشريك، البند ٢) القدّ النقدي للاستبعاد: الواجهة كانت بتعرض العدد بس،
  -- والإيراد المعروض ممكن يكون على أساس أوسع من نطاق الهامش. المبلغ ده بيقول القدّ.
  v_cross_tenant_amount numeric := 0;
  -- (مراجعة ١٠١، البند ٤) بنود موجودة وإيرادها صفر ⇒ النسبة مش محسوبة، مش ٠٪.
  v_zero_revenue boolean := false;
  v_thirty timestamptz := now() - interval '30 days';
  v_sixty timestamptz := now() - interval '60 days';
  v_ninety timestamptz := now() - interval '90 days';
  v_six_months_start timestamptz := date_trunc('month', now() - interval '5 months');
  v_today_start timestamptz := date_trunc('day', now());
  v_month_start timestamptz := date_trunc('month', now());
BEGIN
  -- (البند ١) مرجع واحد للشركة: نفس الدالة اللي سياسات RLS بتستخدمها، وبترفض
  -- الحساب الموقوف (ACCOUNT_INACTIVE). get_user_tenant_id كانت بتتخطى الفحص ده.
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RETURN jsonb_build_object('error', 'no_tenant');
  END IF;

  -- H15/6.4: quotations_count في الـMV جاي من الجدول الميت (صفر)، فمش بناخده منه أبدًا.
  -- الباقي بنقراه من الـMV لو مُعبّأ، وإلا من الجداول الحقيقية.
  IF (SELECT relispopulated FROM pg_class WHERE oid = 'public.mv_dashboard_counts'::regclass) THEN
    SELECT customers_count, products_count, invoices_count
      INTO v_customers, v_products, v_invoices
    FROM public.mv_dashboard_counts WHERE tenant_id = v_tenant;
  END IF;
  SELECT COUNT(*) INTO v_quotations FROM quotes WHERE tenant_id = v_tenant;

  IF v_customers IS NULL THEN
    SELECT COUNT(*) INTO v_customers FROM customers WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_products  FROM products  WHERE tenant_id = v_tenant;
    SELECT COUNT(*) INTO v_invoices  FROM invoices  WHERE tenant_id = v_tenant;
    -- H15/6.4: quotations جدول ميت — المصدر quotes
    SELECT COUNT(*) INTO v_quotations FROM quotes WHERE tenant_id = v_tenant;
  END IF;

  SELECT COUNT(*) INTO v_current_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_thirty;
  SELECT COUNT(*) INTO v_previous_period FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_sixty AND created_at < v_thirty;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('month', to_char(month_start, 'YYYY-MM'), 'sales', total_sales) ORDER BY month_start), '[]'::jsonb)
  INTO v_monthly
  FROM (
    SELECT date_trunc('month', created_at) AS month_start, COALESCE(SUM(total_amount), 0)::numeric AS total_sales
    FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_six_months_start AND public.is_approved_invoice(status, approval_status)
    GROUP BY date_trunc('month', created_at)
  ) m;

  SELECT COALESCE(SUM(total_amount), 0) INTO v_today_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_today_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(total_amount), 0) INTO v_mtd_revenue FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_month_start AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_outstanding_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND public.is_approved_invoice(status, approval_status);
  SELECT COALESCE(SUM(GREATEST(total_amount - COALESCE(paid_amount, 0), 0)), 0) INTO v_overdue_ar
  FROM invoices WHERE tenant_id = v_tenant AND COALESCE(paid_amount, 0) < total_amount AND due_date IS NOT NULL AND due_date < CURRENT_DATE AND public.is_approved_invoice(status, approval_status);
  -- Cash balance comes from the ledger (cash 1110 + banks 1120), which every
  -- payment and receipt already posts to. cash_registers stays as a fallback
  -- for tenants that keep registers instead of ledger postings.
  SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
  FROM chart_of_accounts WHERE tenant_id = v_tenant AND code IN ('1110', '1120');
  IF v_cash_balance = 0 THEN
    SELECT COALESCE(SUM(current_balance), 0) INTO v_cash_balance
    FROM cash_registers WHERE tenant_id = v_tenant AND is_active = true;
  END IF;
  SELECT COUNT(*) INTO v_pending_approvals FROM invoices WHERE tenant_id = v_tenant AND approval_status = 'pending';
  SELECT COALESCE(SUM(total_amount), 0) INTO v_credit_sales_90 FROM invoices WHERE tenant_id = v_tenant AND created_at >= v_ninety AND public.is_approved_invoice(status, approval_status);

  v_dso := CASE WHEN v_credit_sales_90 > 0 THEN ROUND((v_outstanding_ar / v_credit_sales_90 * 90)::numeric, 1) ELSE 0 END;

  -- W2-D1 (مراجعة #96، البند ٢): بند مشاور على شركة تانية = حجب الحقول المتأثرة بس.
  -- اللوحة ترجع عادية وكل العدادات من صفوف الشركة النشطة بس (مفيش رقم بيعدّي من
  -- شركة تانية)، لكن حقول الهامش بتبقى NULL: هامش ناقص يبان كامل غلط أكبر من غيابه.
  -- التفاصيل بتتسجل للسيرفر، والمستدعي بيشوف علامة محايدة بس — مش تفاصيل بنية البيانات.
  -- (مراجعة #96، قرار منتج ٣١ ديسمبر) نافذة الفحص = نافذة المؤشر نفسها (الشهر الحالي).
  -- صف قديم خارج الشهر مالوش علاقة بالهامش الحالي، وحجب رقم سليم بسببه بيخلي المؤشر
  -- ما يتقراش أبدًا — والأمان اللي بيخلي الرقم ما يتقراش مش أمان.

  -- (مراجعة #96، البند ٢) **نفس مجموعة الصفوف** اللي الهامش بيحسب عليها بالحرف:
  -- نفس شرط الاعتماد (`is_approved_invoice`)، ونفس `ii.tenant_id = v_tenant`،
  -- ونفس `LEFT JOIN products ... AND p.tenant_id = v_tenant`. الفحص الأوسع كان
  -- بيحجب هامشًا مش داخل فيه أصلًا: فاتورة غير معتمدة، أو بند مش من صفوف شركتنا.
  -- اللي بيفضل مشتبهًا هو البند اللي **داخل** حساب الهامش ومنتجه مش من شركتنا —
  -- ساعتها الـLEFT JOIN بياخد تكلفة صفر والهامش بيطلع أكبر من الحقيقة.
  SELECT count(*) INTO v_suspect
  FROM invoice_items ii
    JOIN invoices inv ON inv.id = ii.invoice_id
    LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
   WHERE ii.tenant_id = v_tenant
     AND inv.tenant_id = v_tenant
     AND inv.created_at >= v_month_start
     AND public.is_approved_invoice(inv.status, inv.approval_status)
     AND ii.product_id IS NOT NULL
     AND p.id IS NULL;

  -- (مراجعة #101، البند ٥) المقارنة على **نفس الأساس**: البسط مجموع بنود، والمقام
  -- كان مجموع إجماليات فواتير — فأي فاتورة إجماليها مش مساوي بنودها (خصم، ضريبة،
  -- إجمالي مكتوب، أو فاتورة بلا بنود) كانت بتدّي نسبة من مجموعتين مختلفتين بلا
  -- علامة. الحل مش تعليم الحالة: المقام بقى بيتقري من **نفس صفوف البسط** (إيراد
  -- البنود = unit_price × quantity، نفس شرط الاعتماد ونفس نافذة الشهر ونفس فلتر
  -- الشركة)، والفرق بين إجمالي الفاتورة وأساس البنود بيتعدّ في `basis_rows`.
  SELECT count(*) INTO v_basis_rows
  FROM invoices inv
   WHERE inv.tenant_id = v_tenant
     AND inv.created_at >= v_month_start
     AND public.is_approved_invoice(inv.status, inv.approval_status)
     AND inv.total_amount IS DISTINCT FROM (
       SELECT COALESCE(SUM(ii.unit_price * ii.quantity), 0)
         FROM invoice_items ii
        WHERE ii.invoice_id = inv.id AND ii.tenant_id = v_tenant);

  -- (مراجعة 101) عدد بنود الشهر الحقيقي: بيتقاس **دايمًا**، حتى لو الهامش محجوب.
  -- قبل كده العدّاد كان بيتصفّر في حالة البنود غير الصالحة، فكان بيقول «مفيش بنود»
  -- وفيه بنود. العدّاد بيفضل صح، والحالة بتتعلّم بـ`suspect_rows` مش بصفر.
  SELECT count(*) INTO v_margin_rows
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  WHERE ii.tenant_id = v_tenant
    AND inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND public.is_approved_invoice(inv.status, inv.approval_status);

  -- (مراجعة ١٠١، البند ٢) بنود الشهر اللي فاتورتها **لسه مش معتمدة** (مسودة/معلقة).
  -- من غير العدّاد ده، شهر فيه بنود معلقة بيقول «مفيش بنود» — وده كلام غلط: فيه بنود،
  -- بس مش داخلة الحساب. الحقل ده هو اللي بيخلي العرض يفرّق الحالتين.
  -- (مراجعة الشريك، البند ٤) «غير معتمدة» = مسودة/معلقة. **الملغية مش غير معتمدة**:
  -- فاتورة ملغية خرجت من الحساب بقرار، وحسابها ضمن «مش معتمد» بيوهم ببند معلق مش موجود.
  SELECT count(*) INTO v_month_items_unapproved
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  WHERE ii.tenant_id = v_tenant
    AND inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND inv.status <> 'cancelled'
    AND coalesce(public.is_approved_invoice(inv.status, inv.approval_status), false) = false;

  SELECT count(*) INTO v_month_items_cancelled
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  WHERE ii.tenant_id = v_tenant
    AND inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND inv.status = 'cancelled';

  -- (قرار المراجع) الاستبعاد معلن: أي بند على فاتورة شركة الشركة و`ii.tenant_id`
  -- بتاعته شركة تانية بيتعدّ هنا. **مفيش تغيير سلوك**: الفلتر بيفضل زي ما هو،
  -- والعدّاد بيقول إن الصف كان موجود واتستبعد.
  -- (مراجعة الشريك، البند ١٠) نفس أساس الهامش بالحرف: فاتورة **معتمدة** في نافذة الشهر،
  -- وبند `ii.tenant_id` مش شركة الشركة. قبل كده كان الأساس أوسع (كل الفواتير) فالعدّاد
  -- كان بينسب استبعادًا لأسباب أوسع من الحساب اللي بيتكلم عنه.
  SELECT
    count(*) FILTER (WHERE ii.tenant_id IS NOT NULL AND tn.id IS NOT NULL),
    count(*) FILTER (WHERE ii.tenant_id IS NOT NULL AND tn.id IS NULL),
    count(*) FILTER (WHERE ii.tenant_id IS NULL),
    COALESCE(sum(ii.unit_price * ii.quantity), 0)
  INTO v_cross_tenant, v_cross_tenant_unregistered, v_cross_tenant_unassigned, v_cross_tenant_amount
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN public.tenants tn ON tn.id = ii.tenant_id
  WHERE inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND public.is_approved_invoice(inv.status, inv.approval_status)
    AND ii.tenant_id IS DISTINCT FROM v_tenant;

  -- (مراجعة ١٠١، البند ٤) التكلفة المجهولة بتتقاس **دايمًا**، قبل فرع الحجب.
  -- قبل كده كانت بتتصفّر جوه فرع الحجب (تصفير صريح للعدّاد)، فالعدّاد بيقول صفر
  -- وهو فيه صفوف تكلفتها مجهولة. العدّاد بيقيس الواقع، والحجب بيحجب القيمة مش العدّاد.
  SELECT count(*) FILTER (WHERE p.cost_price IS NULL) INTO v_unknown_cost
  FROM invoice_items ii
  JOIN invoices inv ON inv.id = ii.invoice_id
  LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
  WHERE ii.tenant_id = v_tenant
    AND inv.tenant_id = v_tenant
    AND inv.created_at >= v_month_start
    AND public.is_approved_invoice(inv.status, inv.approval_status);

  IF v_suspect = 0 THEN
    -- البسط والمقام من نفس الاستعلام ونفس الصفوف: هامش البنود وإيراد البنود.
    -- (مراجعة #101) `p.cost_price IS NULL` بيغطي حالتين: صنف تكلفته مش مسجلة، وبند
    -- **بلا منتج** (p.id فاضي ⇒ تكلفته فاضية). الاتنين بيدخلوا الهامش بصفر، فالاتنين
    -- بيتعدّوا في `unknown_cost_rows` — مش الأولى بس.
    SELECT COALESCE(SUM((ii.unit_price - COALESCE(p.cost_price, 0)) * ii.quantity), 0),
           COALESCE(SUM(ii.unit_price * ii.quantity), 0)
      INTO v_gross_margin_value, v_line_revenue
    FROM invoice_items ii
    JOIN invoices inv ON inv.id = ii.invoice_id
    LEFT JOIN products p ON p.id = ii.product_id AND p.tenant_id = v_tenant
    WHERE ii.tenant_id = v_tenant
      AND inv.tenant_id = v_tenant
      AND inv.created_at >= v_month_start
      AND public.is_approved_invoice(inv.status, inv.approval_status);

    -- (مراجعة #101) شهر بلا بنود مش شهر بهامش صفر: الصفر رقم حقيقي، وغياب البنود
    -- مش رقم. فالحقلين بيتحجبوا، والرد بيقول `margin_rows = 0` بدل ما يطبع ٠٪.
    IF v_margin_rows = 0 THEN
      v_gross_margin_value := NULL;
      v_gross_margin_pct := NULL;
      v_line_revenue := NULL;
    ELSE
      -- نسبة على نفس الأساس: نفس صفوف البسط في المقام.
      -- (مراجعة ١٠١، البند ٤) إيراد صفري مش «٠٪»: النسبة مش محسوبة أصلًا. قبل كده
      -- كان بيرجّع 0 بلا علامة، فالصفر كان بيتقري كنسبة حقيقية.
      IF v_line_revenue > 0 THEN
        v_gross_margin_pct := ROUND((v_gross_margin_value / v_line_revenue * 100)::numeric, 1);
      ELSE
        v_gross_margin_pct := NULL;
        v_zero_revenue := true;
      END IF;
    END IF;
  ELSE
    v_gross_margin_value := NULL;
    v_gross_margin_pct := NULL;
    v_line_revenue := NULL;
    -- (مراجعة ١٠١، البند ٤) `v_unknown_cost` ما بيتصفّرش هنا: الحجب بيحجب القيمة،
    -- مش بيغيّر عدد الصفوف اللي تكلفتها مجهولة.
  END IF;


  -- (مراجعة #101) السطر بيتكتب **بعد** الحساب: العدّادات كانت بتتقرا قبله، فالسطر
  -- كان بيقول صفر تكلفة مجهولة وهو لسه ما حسبهاش.
  IF v_suspect > 0 OR v_basis_rows > 0 OR v_unknown_cost > 0 OR v_margin_rows = 0 OR v_month_items_unapproved > 0 OR v_zero_revenue THEN
    IF coalesce(current_setting('w2d1.integrity_logged', true), '') IS DISTINCT FROM v_tenant::text THEN
      RAISE LOG 'DASHBOARD_INTEGRITY: شركة % — بنود مشتبهة % · فواتير إجماليها مش أساس بنودها % · بنود تكلفتها مجهولة % · بنود الشهر % · بنود فواتيرها مش معتمدة % · إيراد بنود صفري %', v_tenant, v_suspect, v_basis_rows, v_unknown_cost, v_margin_rows, v_month_items_unapproved, v_zero_revenue;
      PERFORM set_config('w2d1.integrity_logged', v_tenant::text, true);
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'customers_count', v_customers, 'products_count', v_products,
    'invoices_count', v_invoices, 'quotations_count', v_quotations,
    'current_period_invoices', v_current_period, 'previous_period_invoices', v_previous_period,
    'monthly_sales', v_monthly, 'today_revenue', v_today_revenue, 'mtd_revenue', v_mtd_revenue,
    'outstanding_ar', v_outstanding_ar, 'overdue_ar', v_overdue_ar,
    'cash_balance', v_cash_balance, 'pending_approvals', v_pending_approvals,
    'dso_days', v_dso,
    'gross_margin_value', CASE WHEN v_gross_margin_value IS NULL THEN NULL ELSE ROUND(v_gross_margin_value::numeric, 2) END,
    'gross_margin_pct', v_gross_margin_pct,
    -- البند ٢: علامة صريحة بدل رقم ناقص. الحقول المتأثرة مذكورة بالاسم.
    -- (مراجعة #101) العلامة بقت تحمل تلات معلومات مقيسة: صفوف مشتبهة (حجب)،
    -- وفواتير إجماليها مش أساس بنودها (`basis_rows`)، وصفوف تكلفتها مجهولة فدخلت
    -- بصفر (`unknown_cost_rows` ⇒ `estimated_fields`). التكلفة المجهولة مش صفر:
    -- الهامش اللي فيها **تقديري**، والرد بيقول كده بدل ما يسيبه يبان رقمًا كاملًا.
    'integrity', jsonb_build_object(
      'suspect_rows', v_suspect,
      'basis_rows', v_basis_rows,
      'unknown_cost_rows', v_unknown_cost,
      'margin_rows', v_margin_rows,
      -- (مراجعة ١٠١، البند ٢) بنود الشهر اللي فواتيرها لسه مش معتمدة.
      'month_items_unapproved', v_month_items_unapproved,
      'month_items_cancelled', v_month_items_cancelled,
      'cross_tenant_rows', v_cross_tenant,
      -- (مراجعة الشريك، البند ١) مستأجر مش مسجّل في `public.tenants` ≠ شركة مسجّلة تانية.
      'unregistered_tenant_rows', v_cross_tenant_unregistered,
      -- (مراجعة الشريك، البند ١) الصف مالوش مستأجر خالص — مش «شركة تانية» ومش «غير مسجّل».
      'unassigned_tenant_rows', v_cross_tenant_unassigned,
      -- (مراجعة الشريك، البند ٢) قدّ الإيراد المستبعد بفلتر الشركة، بالجنيه، من نفس الصفوف.
      'excluded_revenue', v_cross_tenant_amount,
      -- (مراجعة الشريك، البند ٤) تغطية الاعتماد على محورها: عشان «الإيراد الصفري»
      -- ما يغطّيش «الموافقة الجزئية» لما الحالتين يجتمعوا.
      'approval_state', CASE
        WHEN v_margin_rows = 0 AND v_month_items_unapproved > 0 THEN 'pending_only'
        WHEN v_month_items_unapproved > 0 THEN 'partial'
        ELSE 'all_approved' END,
      'margin_basis', 'line_items',
      -- (مراجعة ١٠١، البند ٢) حالة واحدة صريحة بدل ما العرض يستنتج السبب من عدّادات.
      -- كل سبب ليه حالة: حجب · بنود مش معتمدة · مفيش بنود · إيراد صفري · تقديري · كامل.
      'margin_state', CASE
        WHEN v_suspect > 0 THEN 'suspect_rows'
        WHEN v_margin_rows = 0 AND v_month_items_unapproved > 0 THEN 'pending_approval'
        -- (مراجعة الشريك، البند ٦) شهر كل فواتيره ملغية مش «مفيش بنود»: فيه بنود،
        -- بس كلها على فواتير ملغية.
        WHEN v_margin_rows = 0 AND v_month_items_unapproved = 0 AND v_month_items_cancelled > 0 THEN 'cancelled_only'
        WHEN v_margin_rows = 0 THEN 'no_rows'
        WHEN v_zero_revenue THEN 'zero_revenue'
        -- (مراجعة الشريك على #101، البند ٣) شهر فيه معتمد وغير معتمد مع بعض: الهامش
        -- بيتحسب من المعتمدة بس، وكان بيرجع «كامل» والباقي بيتشال بصمت.
        WHEN v_month_items_unapproved > 0 THEN 'partial_approval'
        WHEN v_unknown_cost > 0 THEN 'estimated'
        ELSE 'complete' END,
      'partial_fields', CASE
        WHEN v_suspect > 0 THEN jsonb_build_array('gross_margin_value', 'gross_margin_pct')
        WHEN v_margin_rows = 0 THEN jsonb_build_array('gross_margin_value', 'gross_margin_pct')
        WHEN v_zero_revenue THEN jsonb_build_array('gross_margin_pct')
        ELSE '[]'::jsonb END,
      'estimated_fields', CASE
        WHEN v_unknown_cost > 0 THEN jsonb_build_array('gross_margin_value')
        ELSE '[]'::jsonb END,
      'code', CASE
        WHEN v_suspect > 0 THEN 'DASHBOARD_DATA_INCOMPLETE'
        WHEN v_margin_rows = 0 AND v_month_items_unapproved > 0 THEN 'DASHBOARD_MARGIN_PENDING_APPROVAL'
        WHEN v_margin_rows = 0 AND v_month_items_unapproved = 0 AND v_month_items_cancelled > 0 THEN 'DASHBOARD_MARGIN_CANCELLED_ONLY'
        WHEN v_margin_rows = 0 THEN 'DASHBOARD_MARGIN_NO_ROWS'
        WHEN v_zero_revenue THEN 'DASHBOARD_MARGIN_ZERO_REVENUE'
        WHEN v_month_items_unapproved > 0 THEN 'DASHBOARD_MARGIN_PARTIAL_APPROVAL'
        ELSE NULL END),
    -- البند ١: الشركة اللي اتقرأت أرقامها ظاهرة في النتيجة — قابلة للفحص.
    'tenant', jsonb_build_object('id', v_tenant,
                                 'name', (SELECT t.name FROM public.tenants t WHERE t.id = v_tenant))
  );
END;
$body$;

  -- الشكل بيتحدد من **الغلاف** مش من وجود الدالة الداخلية: الجسم الداخلي موجود على
  -- main ككود ميت بعد ما h15 كتب التعريف العام من جديد. فبنكتب على الداخلي بس لما
  -- تكون الدالة العامة فعلًا غلاف بيناديه.
  -- (مراجعة #96، المانع ٢) والهوية بتتقرأ من اللقطة، مش بتتحسب تاني: نفس الهوية
  -- اللي البصمة والتراجع بيشتغلوا عليها.
  select target_signature into _target
    from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000';
  if _target is null then raise exception 'W2-D1: هوية الهدف مش مسجلة قبل التثبيت'; end if;

  -- الهوية المسجلة بالتوقيع الكامل (للـto_regprocedure)، والاسم للتنسيق من غير الأقواس.
  execute format(
    'create or replace function %s() returns jsonb language plpgsql stable security definer set search_path to ''public'' as %L',
    replace(_target, '()', ''), _body);

  -- (مراجعة #96) تسجيل الهدف المعدّل: الاسم + بصمة ما بعد الكتابة، مطبوعين في مخرجات
  -- الترحيل ومحفوظين في اللقطة (target_signature / post_fingerprint).
  raise notice 'W2-D1: أهداف معدّلة = [%] · بصمة الهدف = %', _target,
    md5(pg_get_functiondef(to_regprocedure(_target)));
end $install$;

-- البصمة على **الهدف المسجل**، مش على تعبير بيتحسب تاني وقت القراءة.
update private.w2d1_definition_snapshot
   set post_fingerprint = md5(pg_get_functiondef(to_regprocedure(target_signature)))
 where run_tag = 'W2-D1@20261231023000';

do $$
declare _defs int; _d text; _post text; _target text; _wrap text; _pub text;
begin
  select count(*) into _defs from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000';
  if _defs <> 1 then raise exception 'W2-D1 فشل التحقق: لقطة التعريف % بدل ١', _defs; end if;
  select target_signature, wrapper_signature, post_fingerprint
    into _target, _wrap, _post
    from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000';
  if _target is null then raise exception 'W2-D1: هوية الهدف مش مسجلة'; end if;
  if to_regprocedure(_target) is null then raise exception 'W2-D1: الهدف المسجل % مش موجود', _target; end if;
  _d := pg_get_functiondef(to_regprocedure(_target));

  -- (مراجعة #96، المانع ٢) فحص بقاء ارتباط الغلاف: قبل/بعد، مش الشرط اللي بيفحص نفسه.
  -- الفحص القديم كان بيسأل «لو الغلاف بينادي الجسم، هل الغلاف بينادي الجسم؟» — ما يقدرش يفشل.
  _pub := pg_get_functiondef('public.get_dashboard_overview()'::regprocedure);
  if _wrap is not null then
    if md5(_pub) <> _wrap then
      raise exception 'W2-D1: الغلاف العام اتغيّر بعد التثبيت (بصمته %) — البصمة مش على نفس الهدف', md5(_pub);
    end if;
    if _pub !~ '_money_impl_get_dashboard_overview' then
      raise exception 'W2-D1: الغلاف العام بقى مش بينادي الجسم الداخلي بعد التثبيت';
    end if;
    if _target <> 'public._money_impl_get_dashboard_overview()' then
      raise exception 'W2-D1: الغلاف موجود والكتابة راحت على % بدل الجسم الداخلي', _target;
    end if;
  else
    if _pub ~ '_money_impl_get_dashboard_overview' then
      raise exception 'W2-D1: مفيش غلاف قبل الحزمة وطلع غلاف بعدها — مش هسيب الحالة كده';
    end if;
    if _target <> 'public.get_dashboard_overview()' then
      raise exception 'W2-D1: مفيش غلاف والكتابة راحت على % بدل الدالة العامة', _target;
    end if;
  end if;

  if _d !~ 'ii\.tenant_id = v_tenant' then raise exception 'W2-D1: فلتر شركة بنود الفاتورة مش موجود'; end if;
  if _d !~ 'p\.tenant_id = v_tenant' then raise exception 'W2-D1: شرط شركة المنتج مش موجود'; end if;
  if _d ~ 'can_view_money' then raise exception 'W2-D1: الحزمة دي مش بتلمس بوابة المال'; end if;
  -- (البند ١) مرجع الشركة الموحّد، والشركة ظاهرة في النتيجة
  if _d !~ 'get_current_tenant\(\)' then raise exception 'W2-D1: الدالة مش بتستخدم get_current_tenant()'; end if;
  -- الفحص على النداء نفسه مش على الاسم: التعليق جوه الجسم بيذكر الاسم القديم.
  if _d ~ 'get_user_tenant_id\(' then raise exception 'W2-D1: الدالة لسه بتنادي get_user_tenant_id'; end if;
  if _d !~ '''tenant''' then raise exception 'W2-D1: الشركة مش ظاهرة في النتيجة'; end if;
  -- (البند ٢) مفيش رفض كامل للمستدعي، وفيه علامة سلامة بيانات
  if _d ~ 'DASHBOARD_TENANT_MISMATCH' then raise exception 'W2-D1: مسار الرفض القديم لسه موجود'; end if;
  if _d !~ '''integrity''' then raise exception 'W2-D1: علامة سلامة البيانات مش موجودة'; end if;
  -- (مراجعة #101، البند ٥) المقام من نفس أساس البسط: إيراد البنود، مش إجمالي الفواتير.
  if _d !~ 'v_line_revenue' then raise exception 'W2-D1: النسبة لسه بتقارن أساسين (مفيش v_line_revenue)'; end if;
  if _d ~ 'v_gross_margin_value / v_mtd_revenue' then raise exception 'W2-D1: النسبة لسه بتقسم على إجمالي الفواتير'; end if;
  if _d !~ '''basis_rows''' then raise exception 'W2-D1: عدد الفواتير اللي إجماليها مش أساس بنودها مش ظاهر'; end if;
  -- (مراجعة #101) العدّادات بتتقرا بعد الحساب: السطر بييجي بعد حساب الهامش.
  if strpos(_d, 'DASHBOARD_INTEGRITY') < strpos(_d, 'v_gross_margin_pct :=') then
    raise exception 'W2-D1: سطر الاتساق بيتكتب قبل حساب الهامش والتكلفة المجهولة';
  end if;
  if _d !~ '''margin_rows''' then raise exception 'W2-D1: عدد بنود الشهر مش ظاهر في الرد'; end if;
  -- (مراجعة 101) العدّاد بيتقاس قبل فرع الحجب: صفر وهمي في حالة الحجب مرفوض.
  if strpos(_d, 'v_margin_rows') > strpos(_d, 'IF v_suspect = 0 THEN') then
    raise exception 'W2-D1: عدّاد بنود الشهر بيتحسب جوه فرع الحجب — بيبقى صفر وهمي';
  end if;
  -- (مراجعة #101، البند ٨) التكلفة المجهولة معلَّمة، مش صفر صامت.
  if _d !~ '''unknown_cost_rows''' or _d !~ '''estimated_fields''' then
    raise exception 'W2-D1: التكلفة المجهولة مش معلَّمة في الرد';
  end if;
  -- (مراجعة ١٠١، البند ٢) الحالة الصريحة وعدّاد البنود غير المعتمدة في الرد.
  if _d !~ '''margin_state''' then raise exception 'W2-D1: حالة الهامش الصريحة مش في الرد'; end if;
  if _d !~ '''month_items_unapproved''' then raise exception 'W2-D1: عدّاد البنود غير المعتمدة مش في الرد'; end if;
  if _d !~ '''month_items_cancelled''' then raise exception 'W2-D1: البنود الملغية مش مفصولة عن غير المعتمدة'; end if;
  if _d !~ '''approval_state''' then raise exception 'W2-D1: تغطية الاعتماد مش معلنة على محورها'; end if;
  if _d !~ '''cross_tenant_rows''' then raise exception 'W2-D1: البنود المستبعدة بفلتر الشركة مش معلنة'; end if;
  -- (مراجعة الشريك، البند ١) التلات حالات مفصولة في الرد، ومفيش خلط بينهم.
  if _d !~ '''unregistered_tenant_rows''' then raise exception 'W2-D1: البنود اللي مستأجرها مش مسجّل مش معلنة لوحدها'; end if;
  if _d !~ '''unassigned_tenant_rows''' then raise exception 'W2-D1: البنود اللي مالهاش مستأجر مش معلنة لوحدها'; end if;
  -- (مراجعة الشريك، البند ٢) القدّ النقدي للاستبعاد معلن، مش العدد بس.
  if _d !~ '''excluded_revenue''' then raise exception 'W2-D1: مبلغ الإيراد المستبعد مش معلن'; end if;
  if _d !~ '''cancelled_only''' then raise exception 'W2-D1: شهر كل فواتيره ملغية بيتحسب «مفيش بنود»'; end if;
  -- (مراجعة ١٠١، البند ٤) العدّاد ما بيتصفّرش في فرع الحجب: ممنوع أي تصفير صريح ليه.
  if _d ~ 'v_unknown_cost\s*:=\s*0' then
    raise exception 'W2-D1: عدّاد التكلفة المجهولة بيتصفّر في فرع الحجب';
  end if;
  -- (مراجعة ١٠١، البند ٤) الإيراد الصفري بيمنع النسبة بدل ما يطبع ٠٪.
  if _d !~ 'v_zero_revenue' then raise exception 'W2-D1: حالة الإيراد الصفري مش متعلَّمة'; end if;
  -- (البند ٣/٣) بصمة ما بعد الحزمة مسجلة — بيها التراجع بيرفض الكتابة فوق تعريف أحدث
  if _post is null then raise exception 'W2-D1: بصمة ما بعد الحزمة مش مسجلة'; end if;
  if _post <> md5(_d) then raise exception 'W2-D1: بصمة التعريف المركّب مش مطابقة للمسجل'; end if;
  perform set_config('request.jwt.claim.sub', '', true);
  if (public.get_dashboard_overview()->>'error') is distinct from 'no_tenant' then
    raise exception 'W2-D1: مسار الخدمة من غير هوية ما رجّعش no_tenant';
  end if;
  raise notice 'W2-D1: نطاق الشركة مثبت · مرجع شركة واحد · حقول الهامش محجوبة عند التعارض · بوابة المال مش متلمسة';
end $$;

commit;
