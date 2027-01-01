-- 20261216151000_invoice_money_rpc_gate.sql  (v18)
-- حزمة المبالغ — المرحلة ١: بوابة على دوال قراءة المبالغ.
--
-- مسودة للمناقشة مع الشريك، مش طلب إذن تنفيذ.
--
-- السبب: الحزمة بتضيف ضابط عرض مبالغ على المسارات المحددة تحت.
--
-- السياسة (افتراضيًا ممنوع): مدير النظام والمحاسب بس هما اللي بيشوفوا المال.
-- مدير النظام = user_roles.role = 'admin' في الشركة الحالية، بغض النظر عن
-- custom_role_id — نفس تعريف RLS بالحرف: public.has_role(auth.uid(), 'admin')
-- (١٤٨ سياسة RLS بتستخدم has_role مع admin، وصفر سياسة بتقارن العمود بنص 'admin').
-- الفصل مقصود: حكم المستخدم في RLS واحد، فمايصحّش البوابة تحكم بتعريف تاني.
-- أما custom_roles.base_role = 'admin' فمالوش أثر في RLS، فما بيمنحش استثناء هنا
-- كمان، وبيتعامل كغير مدير (وتحقق الملف بيبلّغ بأي دور بالشكل ده).
--
-- استثناء المحاسب على الحقول بس، مش على القسم: المحاسب بيعدّي فحص صلاحية القسم
-- زي أي مستخدم، وبعد كده بيعدّي صفوف الحقول. الاستثناء ما بيتجاوزش فحص القسم ولا
-- المنع الصريح.
--
-- الأسبقية عند تعدد صفوف الدور:
--   ١. has_role(auth.uid(), 'admin') — أي صف role='admin' في الشركة الحالية → عدّى.
--   ٢. صفر صفوف دور → منع برسالة مستقلة M-01 (بيتفحص قبل المنع الصريح).
--   ٣. منع صريح على حقول القسم المطلوب (role_field_permissions.can_view=false على
--      أي حقل من حقول _section) → منع. المنع على قسم تاني مش بيقفل القسم ده.
--   ٤. فحص القسم لكل صف على حدة، وحكم الصف = استثناء المستخدم الفردي على
--      (v_uid, _section) لو موجود (سماح أو منع)، وإلا صلاحية الدور. بعدها: كلهم سماح
--      → سماح · كلهم منع → منع · تعارض → منع برسالة «مش قادر أحدد صلاحيتك…».
--   ٥. بعد اجتياز فحص القسم: أي صف محاسب (نظامي أو مخصص) → عدّى صفوف الحقول.
--   ٦. وإلا لازم صف سماح صريح على حقول القسم المطلوب لأحد أدوار المستخدم.
-- كل الرفض بنفس ERRCODE 42501 ونفس النص على invoices و customers.
--
-- مصدر صلاحية القسم لكل صف:
--   • صف بدور مخصص → role_section_permissions لدور المستخدم المخصص في الشركة الحالية.
--   • صف بدور نظامي (custom_role_id IS NULL) → **public.role_section_baseline**
--     (role app_role, section text, action text) — ده المصدر الحقيقي لصلاحيات
--     الأدوار النظامية، وهو نفس الجدول اللي effective_section_permission_full
--     وuser_permission_matrix بيقروا منه. الدليل: فيه صف
--     (accountant, invoices, view) و(accountant, customers, view) بـsource='policy'.
--     فالمحاسب النظامي بيعدّي فحص القسم من مصدر حقيقي، ومش استثناء ملفّق.
-- الصفوف المطلوبة في role_section_baseline (الحزمة ما بتنشئش صفوف):
--   (accountant, invoices, view) · (accountant, customers, view)
--   وbase_role الفاضي مش حالة رفض: الدور المخصص اللي base_role بتاعه فاضي بيتعامل
--   كغير مدير وغير محاسب، وبيكمّل على مسار صلاحية القسم وصفوف الحقول عادي.
--   M-02 محصورة في المرجع المفقود (صف user_roles بيشاور على دور مش موجود) — الحالة
--   دي مكسورة فعلًا. إصلاح base_role للأدوار المزروعة ملف منفصل
--   20261210590000_fill_default_custom_role_base_role.sql — تغيير تصنيف أدوار
--   وصلاحيات = قرار منفصل عن ضابط القراءة، وله مراجعته.
--   دي اللي مسار المحاسب النظامي بيعتمد عليها. الـDO بلوك في أول الملف بيفشل
--   **وقت التطبيق** برسالة BASELINE_MISSING لو أي صف ناقص (فشل مغلق). وجودها على
--   الهدف **الآن غير متحقق** — الحزمة ما بتثبتش وجودها.
--   ملاحظة: effective_section_permission نفسها بترجّع منع دايمًا لصف بلا دور مخصص
--   (بتقرأ custom_role_id ولو NULL ترجّع false)، فالحزمة ما بتستخدمهاش للمسار ده؛
--   بتستخدم الجدول اللي هو مصدرها الطبيعي. الدالة المشتركة نفسها ما اتلمستش
--   (٢٠ دالة و٢١٧ سياسة RLS بتعتمد عليها).
--
-- الهوية: التوقيع private.can_view_money(_section text) — بلا أي وسيط هوية، والدالة
-- بتاخد auth.uid() جوّه جسمها، فمستحيل غلاف يبعت مستخدم تاني. الأغلفة الثمانية
-- بتنادي private.can_view_money('<section>')، والوسيط الوحيد في توقيعاتهم هو
-- _customer_id / التواريخ، وكلها مش هوية.
-- العلامة NAZRA-MONEY-GATE:v1 موجودة في جسم الـ٨ (٨/٨ من الكتالوج). الفحص الآلي
-- موجود كدالة: private.nazra_money_gate_assert() + supabase/checks/assert_money_gate.sql
-- + سكربت package.json باسم db:assert-money-gate. الريبو مالوش مسار مزامنة آلي
-- (CI مافيهوش خطوة migrations)، فالسكربت **مش متوصل** بأي مسار تلقائي — بيتنادى
-- يدويًا أو من أي pipeline يتضاف بعدين.
--
-- المنع الصريح: user_permission_overrides هو الحكم الغالب لصف القسم المطلوب
-- (auth.uid(), _section) — سماح صريح بيعدّي، ومنع صريح بيمنع، حتى للمحاسب. وأي
-- role_field_permissions.can_view = false على أي حقل من حقول القسم المطلوب بيمنع
-- قبل استثناء المحاسب. منع قسم مش بيقفل قسم تاني.
--
-- حكم الحقول خاص بالقسم، مش مجموعة واحدة. الأسماء بقت **أسماء حقيقية** من جرد
-- مفاتيح ١٦ ديسمبر ٢٠٢٦ (private.money_field_real):
--   invoices : subtotal · discount_amount · tax_amount · total_amount · paid_amount
--              (أعمدة جدول invoices — مفيش دالة get_invoices، القايمة بتتقرا بالـRLS)
--   customers: total_purchases · total_payments · total_outstanding · avg_invoice_value ·
--              total_credit_notes · clv · overdue_90 · debit · credit · running_balance ·
--              balance_before · balance_after · bucket_*.amount · monthly_data.* ·
--              top_products.* · credit_limit · current_balance · opening_balance ·
--              total_purchases_cached (مفاتيح الدوال الستة + أعمدة الجدول)
--   dashboard: today_revenue · mtd_revenue · outstanding_ar · overdue_ar · cash_balance ·
--              gross_margin_value · gross_margin_pct · dso_days · monthly_sales.sales
-- السماح بيتقري من الأسماء الحقيقية **بس**. المنع بيقبل الأسماء القديمة كمان
-- (money · remaining عبر private.money_field_legacy) لأن صفوفها بيانات تقييد
-- موجودة، وإسقاطها بيوسّع الوصول. صف سماح باسم قديم بلا أثر. الحالة الفاضية منع.
--
-- لوحة التحكم (get_dashboard_overview): قرأتها كلها. المبالغ اللي فيها كلها من
-- invoices (total_amount, paid_amount, outstanding_ar, overdue_ar, الإيراد، DSO،
-- هامش الربح) + رصيد نقدي من الأستاذ (cash 1110 + banks 1120).
-- رصيد النقد ده **مبلغ** بالتعريف، وخاضع لحكم اللوحة ككل (الدالة كلها متبوّبة
-- بمفتاح dashboard) — مش لحماية مستقلة على مستوى الحقل. مفيش أي قراءة لمبالغ
-- العملاء: customers بتتقرأ كعدّ بس (customers_count).
--
-- فصل مفتاح الداشبورد: قرار محمد كان عن «مبالغ فواتيرهم»، ومجاميع اللوحة مش
-- داخلة فيه؛ وسماح الفواتير مش المفروض يفتح اللوحة. فالداشبورد بقى قسم مستقل:
--   • فحص صلاحية القسم بتاعه بيقعد على 'invoices' (اللوحة سطح مبالغ فواتير، ومالهاش
--     قسم في كتالوج الصلاحيات) — فمين معندوش وصول للفواتير أصلًا مش هيوصل اللوحة.
--   • صفوف السماح والمنع بتتقري من قسم 'dashboard' نفسه — فصف سماح على الفواتير
--     لوحده **مش** بيفتح اللوحة، ولازم صف سماح صريح على 'dashboard'.
--   • المحاسب والمدير زي ما هما: بيعدّوا استثناء/تعريف.
--   • اللوحة **مش بترفض**: مين مالوش سماح على مبالغ اللوحة بياخد الأعداد بس —
--     الغلاف بيشيل ٩ مفاتيح (today_revenue · mtd_revenue · outstanding_ar ·
--     overdue_ar · cash_balance · gross_margin_value · gross_margin_pct · dso_days ·
--     monthly_sales) ويسيب السبعة أعداد + مفتاح money_restricted = true — الرد المُرشّح
--     بيتبني من **قايمة سماح صريحة** (allowlist) للحقول الآمنة، وأي مفتاح جديد في
--     رد الدالة الداخلية بيتحجب تلقائيًا لحد ما يتضاف للقايمة. الرد الكامل
--     (سماح · مدير · محاسب) ما فيهوش المفتاح ده أصلًا. الرفض الصريح (M-01 · M-02 · تعارض الأدوار)
--     لسه بيرمي قبل أي قراءة. مسار {error: no_tenant} بتاع الدالة الداخلية زي ما هو.
-- الحقول المغطاة في قسم dashboard: التسعة الحقيقية (today_revenue · mtd_revenue ·
-- outstanding_ar · overdue_ar · cash_balance · gross_margin_value · gross_margin_pct ·
-- dso_days · monthly_sales.sales). أي مفتاح تاني بيتشال بالقايمة الصريحة.
--
-- =====================  تغييرات v17  =====================
-- فحص القسم بقى بنداء **public.effective_section_permission(auth.uid(), القسم, 'view')**
-- بدل منطق خاص بالبوابة. السبب: الواجهة بتقرا الدالة دي، والبوابة كانت بتقرا
-- role_section_baseline بنفسها لأدوار النظام — جدولين بيحكموا على نفس الحاجة
-- بنتيجتين. دلوقتي الاتساق بالبناء.
-- اللي اتشال من البوابة: قراءة role_section_permissions وrole_section_baseline
-- وuser_permission_overrides في فحص القسم (الدالة بتملكهم).
-- اللي فضل: استثناء المدير (قرار محمد: الأدمن ما بيتمنعش أبدًا)، منع الحقول
-- الصريح، استثناء المحاسب، وسماح الحقول — كلهم زي v16.
-- قسم الداشبورد: 'dashboard' بالحرف (v18). قبلها كان 'invoices' — وده كان بيفتح
-- RPC اللوحة لناس شاشة /dashboard مقفولة عليهم في التطبيق.
-- انحراف واحد باقٍ عن التطبيق، مكتوب:
--   تعدد أدوار المستخدم في نفس الشركة: توقف صريح (الدالة بتحل صف واحد).
-- استثناء المدير قبل النداء **زايد ومتوافق**: تعريف البناء للدالة بيرجّع true
-- للمدير بـhas_role، فالبوابة بتوصل لنفس النتيجة؛ سايبينه كطبقة أولى صريحة.
-- حارس ٠-ب (صفوف role_section_baseline) فضل زي ما هو **كفحص جاهزية بيانات**:
-- بيتحقق إن الكتالوج فيه الصفوف اللي التطبيق محتاجها، ومش شرط للبوابة بعد v17
-- (البوابة ما بتقراش role_section_baseline خلاص — فحص القسم بقى بنداء دالة
-- التطبيق). لو الحارس وقف، المشكلة في بيانات الكتالوج، مش في البوابة.

-- النطاق — ٨ دوال (كلها نقاط دخول عامة، والأجسام الأصلية بتتحول لـ_money_impl_*):
--   get_unpaid_invoices_summary() → invoices
--   get_dashboard_overview() → dashboard (مفتاح مستقل، بيقعد على فحص قسم invoices)
--   get_customer_statement(uuid, date, date) → customers
--   get_customer_financial_summary(uuid) → customers
--   get_customer_aging(uuid) → customers
--   get_customer_health_score(uuid) → customers
--   get_customer_chart_data(uuid) → customers
--   get_monthly_sales_decline() → invoices
-- التبعيات: auth.uid() · public.get_current_tenant() · public.user_roles ·
-- public.custom_roles · public.role_section_permissions · public.role_section_baseline ·
-- public.user_permission_overrides · public.role_field_permissions.
-- المنح بعد الحزمة: authenticated للثمانية · service_role لـget_unpaid_invoices_summary
-- وget_customer_statement وget_monthly_sales_decline (نفس اللي كانوا عليه قبل الحزمة) ·
-- anon مسحوب من الكل · private.can_view_money مسحوب من authenticated و anon.
--
-- استدعاءات دور الخدمة المشروعة: بحثت في الكود المحلي (src + supabase/functions) —
-- الثمانية كلهم بيتنادوا من الواجهة بـrpc() بجلسة المستخدم، ومفيش أي استدعاء
-- بـservice_role. المنح لـservice_role محفوظ زي ما كان في المستودع قبل الحزمة
-- للثلاثة، مش مضيّق ولا موسّع. على الهدف: غير مقاس.
--
-- حدود التغطية: التغطية محصورة في الدوال الثمانية المسمّاة أدناه؛ فيه قراءات
-- مباشرة للمبالغ خارج نطاق الملف، وعددها وفئاتها متاح للمراجعة عند الطلب مش في
-- الملف.
--
-- غير المتحقق على الهدف: المخطط (schema) · الملكية (ownership) · توقيع
-- get_customer_statement على القاعدة المنشورة. كل القياس محلي.
--
-- سياق الشركة: اتراجع اتساق سياق الشركة في سبعة مسارات من الثمانية بالكود.
-- في اختبار محلي لنقطة دخول لوحة التحكم لمستخدم من غير شركة افتراضية، رجعت رفض
-- (42501). توحيد سياق لوحة التحكم بند منفصل، واللوحة ما اتغيّرتش في الحزمة دي.
--
-- الجرد المحلي مالوش استدعاءات لدور الخدمة على الدوال الثمانية؛ واستخدامات الهدف
-- غير متحققة.
--
-- التحقق بعد المزامنة (مهم): الميجريشن 20261209131500_repo_sync_04_functions_stale_32.sql
-- بيعيد تعريف سبع دوال من الثمانية (كلهم ما عدا get_customer_statement)، وهو سابق
-- للحزمة فترتيب الملفات لوحده مش ضمان: أي مزامنة لاحقة بترجّع تعريفات قديمة بتلغي
-- البوابة بصمت. بعد كل مزامنة:
--   ٠. علامة الحماية: pg_get_functiondef لكل واحدة من الثمانية لازم يحتوي
--      NAZRA-MONEY-GATE:v1. لو ناقصة في أي واحدة، المزامنة أرجعت تعريف قديم.
--   ١. لكل دالة من الثمانية: الاسم العام موجود وجسمه بينادي
--      private.can_view_money('<section>') — استعلام على pg_get_functiondef.
--   ٢. تأكد إن نسخة _money_impl_<name> موجودة لكل واحدة (الدالة ما اتحولتش مرتين).
--   ٣. تأكد إن anon مش عنده EXECUTE على أي واحدة (has_function_privilege).
--   ٤. شغّل حالة اختبار واحدة: مستخدم بلا صفوف سماح لازم يترفض بـ42501 من الغلاف.
-- لو أي واحدة فشلت، المزامنة أرجعت تعريف قديم ولازم الحزمة تتطبق من جديد.
--
-- تغيير الافتراضي مقصود: العرض الحالي في المستودع بيعرض المبالغ لما مفيش صفوف، لكن
-- ده بسبب إن الجدول فاضي مش لأنه تصميم. بعد التطبيق أي دور مالوش صف صريح هيتحجب.
-- خطة الانتقال: تتكتب الصفوف الصريحة للأدوار اللي المفروض تفضل شايفة المبالغ من
-- شاشة الصلاحيات **قبل** التطبيق (مدير النظام والمحاسب مستثنيين من صفوف الحقول).
--
-- الحزمة بتغيّر تعريفات نقاط الدخول دي ومنح تنفيذها، وبتستبدل واجهات القراءة بأغلفة؛
-- ده تغيير سلوك كائنات قاعدة البيانات حتى لو منطق القراءة الأصلي ما اتلمسش.
--
-- أثر غياب التصنيف على استثناء المحاسب: دور مخصص محاسب وbase_role بتاعه فاضي مش
-- هيتحسب محاسب، فهيخسر استثناء صفوف الحقول ويلزمه صف سماح صريح لحد ما التصنيف
-- يتصلح. ده أثر حقيقي على المحاسبين بدور مخصص.
-- ترتيب المعالجة: إصلاح التصنيف (20261210590000) يسبق البوابة أو يتطبّق معاها،
-- وله مراجعته وإذنه المستقلين — مش داخل إذن البوابة. الأعداد من تقرير الأثر
-- المرفق بالتشغيل، مش تقديرات.
--
-- حدود الفحص (مسجّلة):
--   • فحص العلامة نصّي: بيثبت وجود النص في جسم الدالة، مش إن الفحص بيتنفذ قبل
--     إرجاع البيانات. ده حد معروف.
--   • الفحص مش مربوط بمزامنة آلية — الريبو مالوش pipeline، وبيتنادى يدويًا.
--
-- التحقق (بناء محلي نضيف: قاعدة جديدة من كل الـmigrations ثم الملف ده): ٢٤ حالة في
-- جدول الاختبارات المرفق مع التقرير.
-- تشغيل إضافي محلي على نقطة دخول لوحة التحكم (مش ضمن جدول الحالات): مستخدم من غير
-- شركة افتراضية → رفض 42501.
--
-- =====================  تغيير معايير عن طلب v7 الأصلي  =====================
--   • غياب إسناد محاسب: كان شرط توقف، بقى تحذير.
--     السبب: غياب محاسب معيّن حالة بيانات مش خطر سكيمة، ومش صح يمنع تطبيق البوابة
--     كلها. بعد التطبيق المبالغ بتفضل للمدير لحد ما يتعيّن محاسب.
--   • الأدوار غير المصنّفة: كانت «كل الأدوار المخصصة» شرط، بقت «المستخدمة منها بس»
--     شرط، والإجمالي بيتطبع تحذير.
--     السبب: دور مخصص مالوش أي إسناد مستخدم مش بيأثر على مين بيشوف المبالغ، فحالة
--     غير مؤثرة مش لازم تمنع الشغل.
--   (الأرقام في سطر تقرير الأثر (٦) لسه بتعدّ كل الأدوار المخصصة زي الأصل — التحذير
--   بيطبع الفرق بين الإجمالي والمستخدم.)
--
BEGIN;

-- ٠-د) حارس أرقام الأثر — قبل أي DDL. نفس تعبيرات تقرير الأثر (٦) بالحرف.
-- المعايير: متعارض = ٠ · مرجع مفقود = ٠ · أدوار مخصصة مستخدمة غير مصنّفة = ٠ · غياب محاسب = تحذير.
DO $$
DECLARE
  v_multi int; v_conflict int; v_empty_base int; v_dangling int;
  v_unclassified_in_use int;
BEGIN
  SELECT count(*) INTO v_multi FROM (
    SELECT ur.user_id, ur.tenant_id FROM public.user_roles ur
    GROUP BY ur.user_id, ur.tenant_id HAVING count(*) > 1) m;

  SELECT count(*) INTO v_conflict FROM (
    SELECT ur.user_id, ur.tenant_id
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    GROUP BY ur.user_id, ur.tenant_id
    HAVING count(*) > 1
       AND bool_or(CASE WHEN ur.custom_role_id IS NOT NULL THEN EXISTS (
             SELECT 1 FROM public.role_section_permissions rsp
             WHERE rsp.role_id = ur.custom_role_id AND rsp.section = 'invoices' AND rsp.tenant_id = ur.tenant_id AND rsp.can_view)
           ELSE EXISTS (SELECT 1 FROM public.role_section_baseline rsb WHERE rsb.role = ur.role AND rsb.section = 'invoices' AND rsb.action = 'view') END)
       AND bool_or(CASE WHEN ur.custom_role_id IS NOT NULL THEN NOT EXISTS (
             SELECT 1 FROM public.role_section_permissions rsp
             WHERE rsp.role_id = ur.custom_role_id AND rsp.section = 'invoices' AND rsp.tenant_id = ur.tenant_id AND rsp.can_view)
           ELSE NOT EXISTS (SELECT 1 FROM public.role_section_baseline rsb WHERE rsb.role = ur.role AND rsb.section = 'invoices' AND rsb.action = 'view') END)
  ) c;

  SELECT count(*) INTO v_empty_base FROM public.custom_roles cr WHERE cr.base_role IS NULL;
  SELECT count(*) INTO v_dangling FROM public.user_roles ur
   LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE ur.custom_role_id IS NOT NULL AND cr.id IS NULL;
  SELECT count(DISTINCT cr.id) INTO v_unclassified_in_use
    FROM public.custom_roles cr
    JOIN public.user_roles ur ON ur.custom_role_id = cr.id
   WHERE cr.base_role IS NULL;

  -- شرط صارم: بس الأدوار المخصصة المستخدمة. دور مالوش إسناد مستخدم مش بيأثر على
  -- مين بيشوف المبالغ، فمش بيمنع التطبيق.
  IF v_conflict <> 0 OR v_dangling <> 0 OR v_unclassified_in_use <> 0 THEN
    RAISE EXCEPTION 'GATE_IMPACT_REJECTED: conflicted=% · dangling=% · unclassified_in_use=% · unclassified_total=%',
      v_conflict, v_dangling, v_unclassified_in_use, v_empty_base USING ERRCODE = '42501';
  END IF;

  IF v_empty_base > v_unclassified_in_use THEN
    RAISE WARNING 'تحذير مش مانع: فيه % دور مخصص بلا base_role منهم % بس عليهم إسنادات مستخدمين. غير المستخدمين مش بيأثروا على حجب المبالغ.', v_empty_base, v_unclassified_in_use;
  END IF;
END $$;

-- ٠-هـ) حارس شروط المحاسب/التصنيف — قبل أي DDL.
DO $$
DECLARE
  v_acct_role int;
  v_acct_dup int;
  v_unclass int;
  v_acct_assign int;
BEGIN
  -- النطاق مطابق للحي: الأدوار tenant-scoped (صف لكل مستأجر)، وممكن تكون عامة
  -- (tenant_id IS NULL) في بيئات تانية. صف واحد لكل مستأجر → يشتغل؛
  -- تكرار الاسم داخل نفس المستأجر → توقف؛ صفر → تحذير مش توقف.
  SELECT count(*) INTO v_acct_role
    FROM public.custom_roles cr
   WHERE cr.name = 'محاسب' AND cr.base_role = 'accountant';

  SELECT count(*) INTO v_acct_dup
    FROM (SELECT coalesce(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid) AS scope
            FROM public.custom_roles
           WHERE name = 'محاسب'
           GROUP BY 1
          HAVING count(*) > 1) x;

  SELECT count(DISTINCT cr.id) INTO v_unclass
    FROM public.custom_roles cr
    JOIN public.user_roles ur ON ur.custom_role_id = cr.id
   WHERE cr.base_role IS NULL;

  SELECT count(*) INTO v_acct_assign
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE COALESCE(cr.base_role, ur.role) = 'accountant';

  -- شرط توقف: صف المحاسب المزروع لازم يكون مصنّف، ومفيش دور مستخدم بلا تصنيف.
  -- غياب محاسب معيّن حالة بيانات مش خطر سكيمة، فبيتطبع تحذير مش بيوقف التطبيق.
  IF v_acct_dup > 0 OR v_unclass <> 0 THEN
    RAISE EXCEPTION 'GATE_PRECONDITION_FAILED: accountant_duplicate_scopes=% · accountant_role=% · in_use_unclassified=% · accountant_assignments=%',
      v_acct_dup, v_acct_role, v_unclass, v_acct_assign USING ERRCODE = '42501';
  END IF;

  IF v_acct_role = 0 THEN
    RAISE WARNING 'ACCOUNTANT_ROLE_ABSENT: مفيش دور «محاسب» مصنّف على أي مستأجر — البوابة هتحجب بالشروط الباقية، ومفيش توقف.';
  END IF;

  IF v_acct_assign = 0 THEN
    RAISE WARNING 'مفيش محاسب معيّن — بعد التطبيق المبالغ هتكون للمدير بس لحد ما يتعيّن محاسب.';
  END IF;
END $$;

-- ٠-و) إعدادات المسارات: خريطة الأدوار النظامية للأدوار المزروعة، وصفوف القسم المطلوبة.
-- لو مستخدم على دور نظامي بلا دور مخصص مطابق، صفوف السماح مش هتوصل له — البوابة
-- بتوقف بدل ما تسيبه محجب بصمت.
DO $$
DECLARE
  r record;
  v_missing text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('admin','مدير النظام'),('sales','موظف مبيعات'),('warehouse','أمين مخزن'),
      ('accountant','محاسب'),('hr','موارد بشرية')
    ) AS v(role_name, seeded_name)
  LOOP
    -- لكل مستخدم على دور نظامي: لازم يكون فيه دور مزروع مطابق بالاسم **داخل مستأجره**
    -- أو صف عام (tenant_id IS NULL). مستأجر مفيهوش الأدوار = بيتخطى، مش بيوقف التطبيق.
    IF EXISTS (
         SELECT 1 FROM public.user_roles ur
          WHERE ur.custom_role_id IS NULL
            AND ur.role = r.role_name::public.app_role
            AND NOT EXISTS (SELECT 1 FROM public.custom_roles cr
                             WHERE cr.name = r.seeded_name
                               AND (cr.tenant_id = ur.tenant_id OR cr.tenant_id IS NULL))) THEN
      v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ' · ' END || r.seeded_name;
    END IF;
  END LOOP;

  IF v_missing <> '' THEN
    RAISE EXCEPTION 'GATE_ROLE_MAPPING_MISSING: مستخدمين على أدوار نظامية بلا دور مزروع مطابق (%) — صفوف السماح مش هتوصلهم', v_missing
      USING ERRCODE = '42501';
  END IF;
END $$;

-- ٠) تحقق بيبلّغ: أي دور مخصص مصنّف base_role = 'admin' بيتعامل كغير مدير.
DO $$
DECLARE
  v_n int;
  v_ids text;
BEGIN
  SELECT count(*), string_agg(id::text, ', ')
    INTO v_n, v_ids
  FROM public.custom_roles cr
  WHERE cr.base_role = 'admin'::public.app_role;

  IF v_n > 0 THEN
    RAISE WARNING 'تصنيف أدوار: فيه % دور مخصص بـbase_role = admin (%) — البوابة بتعاملهم كغير مدير ومش بيمنحوا استثناء المدير. راجعهم من شاشة الصلاحيات.', v_n, v_ids;
  END IF;
END $$;

-- ٠-ب) فحص مسبق: صفوف role_section_baseline المطلوبة. الحزمة ما بتنشئش صفوف؛ لو أي
-- صف ناقص التطبيق بيفشل برسالة واضحة، لأن النقص بيمنع مستخدمين مفروض يفضل عندهم وصول.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('accountant', 'invoices'),
      ('accountant', 'customers')
    ) AS v(role_name, section)
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.role_section_baseline rsb
      WHERE rsb.role = r.role_name::public.app_role
        AND rsb.section = r.section
        AND rsb.action = 'view'
    ) THEN
      RAISE EXCEPTION 'BASELINE_MISSING: مفيش صف role_section_baseline لـ(%, %, view) — التطبيق موقوف لأن ناس مفروض عندهم وصول هيتمنعوا', r.role_name, r.section
        USING ERRCODE = '42501';
    END IF;
  END LOOP;
END $$;

-- ٠-ج) فحص آلي للبوابة: بيتنادى من supabase/checks/assert_money_gate.sql.
-- هل PUBLIC عنده EXECUTE على الدالة دي؟ منحة صريحة (grantee = 0) أو proacl فاضي (NULL).
CREATE OR REPLACE FUNCTION private.public_has_execute(_fn regprocedure)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT coalesce((
    SELECT p.proacl IS NULL OR EXISTS (
             SELECT 1 FROM aclexplode(p.proacl) a
             WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE')
    FROM pg_proc p WHERE p.oid = _fn), false);
$$;

REVOKE ALL ON FUNCTION private.public_has_execute(regprocedure) FROM PUBLIC, authenticated, anon;

CREATE OR REPLACE FUNCTION private.nazra_money_gate_assert()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  r record;
  v_oid regprocedure;
  v_impl regprocedure;
  v_def text;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('get_unpaid_invoices_summary()',                 '_money_impl_get_unpaid_invoices_summary()'),
      ('get_dashboard_overview()',                      '_money_impl_get_dashboard_overview()'),
      ('get_customer_statement(uuid, date, date)',      '_money_impl_get_customer_statement(uuid, date, date)'),
      ('get_customer_financial_summary(uuid)',          '_money_impl_get_customer_financial_summary(uuid)'),
      ('get_customer_aging(uuid)',                      '_money_impl_get_customer_aging(uuid)'),
      ('get_customer_health_score(uuid)',               '_money_impl_get_customer_health_score(uuid)'),
      ('get_customer_chart_data(uuid)',                 '_money_impl_get_customer_chart_data(uuid)'),
      ('get_monthly_sales_decline()',                   '_money_impl_get_monthly_sales_decline()')
    ) AS v(sig, impl)
  LOOP
    v_oid := to_regprocedure('public.' || r.sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'GATE_FN_MISSING: الدالة العامة public.% مش موجودة', r.sig USING ERRCODE = '42501';
    END IF;

    v_impl := to_regprocedure('public.' || r.impl);
    IF v_impl IS NULL THEN
      RAISE EXCEPTION 'GATE_IMPL_MISSING: الدالة الداخلية public.% مش موجودة (الغلاف مالوش جسم)', r.impl USING ERRCODE = '42501';
    END IF;

    v_def := pg_get_functiondef(v_oid);
    IF v_def NOT LIKE '%NAZRA-MONEY-GATE:v1%' THEN
      RAISE EXCEPTION 'GATE_MARKER_MISSING: public.% مش شايلة علامة NAZRA-MONEY-GATE:v1 (تعريف قديم رجع)', r.sig USING ERRCODE = '42501';
    END IF;
    IF v_def NOT LIKE '%can_view_money(%' THEN
      RAISE EXCEPTION 'GATE_CALL_MISSING: public.% مش بتنادي private.can_view_money', r.sig USING ERRCODE = '42501';
    END IF;

    -- PUBLIC مش دور عادي: المنحة الافتراضية بتتحسب من proacl، وproacl فاضي (NULL)
    -- معناه إن PUBLIC عنده EXECUTE.
    IF private.public_has_execute(v_oid) THEN
      RAISE EXCEPTION 'GATE_PUBLIC_EXECUTE: منحة تنفيذ غير متوقعة على دالة عامة: public.%', r.sig USING ERRCODE = '42501';
    END IF;
    IF private.public_has_execute(v_impl) THEN
      RAISE EXCEPTION 'GATE_IMPL_PUBLIC_EXECUTE: منحة تنفيذ غير متوقعة على دالة داخلية: public.%', r.impl USING ERRCODE = '42501';
    END IF;
    IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'GATE_GRANT_MISSING: authenticated مش عنده EXECUTE على public.%', r.sig USING ERRCODE = '42501';
    END IF;
    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'GATE_ANON_EXECUTE: anon عنده EXECUTE على public.%', r.sig USING ERRCODE = '42501';
    END IF;
    IF has_function_privilege('authenticated', v_impl, 'EXECUTE') THEN
      RAISE EXCEPTION 'GATE_IMPL_EXPOSED_AUTHENTICATED: منحة تنفيذ غير متوقعة على دالة داخلية: public.%', r.impl USING ERRCODE = '42501';
    END IF;
    IF has_function_privilege('anon', v_impl, 'EXECUTE') THEN
      RAISE EXCEPTION 'GATE_IMPL_EXPOSED_ANON: منحة تنفيذ غير متوقعة على دالة داخلية: public.%', r.impl USING ERRCODE = '42501';
    END IF;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION private.nazra_money_gate_assert() FROM PUBLIC, authenticated, anon;

-- ١) المحدِّد الوحيد للحكم: الشركة الحالية، ثم الأسبقية أعلاه.
-- خرائط أسماء حقول المبالغ لكل قسم (جرد ١٦ ديسمبر ٢٠٢٦).
-- real = أسماء موجودة فعلًا في الردود/الأعمدة → هي الوحيدة اللي بتسمح.
-- legacy = أسماء قديمة (money · remaining) بلا مقابل في أي رد → بتُقبل في المنع بس،
-- فصف منع قديم يفضل بيمنع، وصف سماح قديم يفضل بلا أثر.
CREATE OR REPLACE FUNCTION private.money_field_real(_section text)
RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE _section
    WHEN 'invoices' THEN ARRAY['subtotal','discount_amount','tax_amount','total_amount','paid_amount']
    WHEN 'customers' THEN ARRAY[
      'total_purchases','total_payments','total_outstanding','avg_invoice_value',
      'total_credit_notes','clv','overdue_90','debit','credit','running_balance',
      'balance_before','balance_after',
      'bucket_0_30.amount','bucket_31_60.amount','bucket_61_90.amount','bucket_90_plus.amount',
      'monthly_data.invoice_total','monthly_data.payment_total',
      'top_products.total_revenue','top_products.total_quantity',
      'credit_limit','current_balance','opening_balance','total_purchases_cached']
    WHEN 'dashboard' THEN ARRAY[
      'today_revenue','mtd_revenue','outstanding_ar','overdue_ar','cash_balance',
      'gross_margin_value','gross_margin_pct','dso_days','monthly_sales.sales']
    ELSE ARRAY[]::text[]
  END $$;

CREATE OR REPLACE FUNCTION private.money_field_legacy(_section text)
RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE _section
    WHEN 'invoices'  THEN ARRAY['money','remaining']
    WHEN 'customers' THEN ARRAY['money']
    WHEN 'dashboard' THEN ARRAY['money','total_amount','paid_amount','remaining']
    ELSE ARRAY[]::text[]
  END $$;

REVOKE ALL ON FUNCTION private.money_field_real(text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION private.money_field_legacy(text) FROM PUBLIC, authenticated, anon;

CREATE OR REPLACE FUNCTION private.can_view_money(_section text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_rows        int;
  v_allow_rows  int;
  v_deny_rows   int;
  v_is_acct     boolean;
  v_claim_role  text;
  v_tenant      uuid;
  v_perm_section text;
BEGIN
  -- مسار الخدمة: لازم الطلب نفسه يكون service_role، مش مجرد غياب هوية.
  IF v_uid IS NULL THEN
    v_claim_role := nullif(current_setting('request.jwt.claims', true), '');
    IF v_claim_role IS NULL THEN
      RETURN false;
    END IF;
    RETURN coalesce(v_claim_role::json ->> 'role', '') = 'service_role';
  END IF;

  -- الشركة الحالية: get_current_tenant() — نفس مصدر بيانات ٧ من الدوال الثمانية
  -- اللي البوابة بتغطيها (كلهم ما عدا get_dashboard_overview). الدالة بترمي
  -- ACCOUNT_INACTIVE للحساب الموقوف، فمفيش فحص مكرر هنا.
  v_tenant := public.get_current_tenant();

  -- v18: كل مسار بيقعد على قسمه بالحرف، والداشبورد على 'dashboard' — نفس القسم
  -- اللي شاشة /dashboard محروسة بيه في التطبيق (navSectionMap.ts:7 prefix '/dashboard'
  -- → section 'dashboard' · SectionGuard.tsx:31 بيمنع لو !can(section,'view') ·
  -- مركّب على كل الصفحات في AdaptiveShell.tsx:103). استخدام 'invoices' كان هيفتح
  -- RPC اللوحة لناس الشاشة مقفولة عليهم في التطبيق.
  v_perm_section := _section;

  -- المدير مش محتاج منح — هو اللي بيمنح.
  -- أي صف دور بـadmin أو super_admin في الشركة الحالية بيتجاوز البوابة بالكامل،
  -- قبل أي بحث عن دور مخصص أو صف حقل. ربط الأدمنز بدور مخصص قرار منفصل،
  -- ومش شرط لتشغيل البوابة: أدمن مش شايف أرقامه بيفتكر النظام باظ.
  IF EXISTS (SELECT 1 FROM public.user_roles ur
              WHERE ur.user_id = v_uid
                AND ur.tenant_id = v_tenant
                AND ur.role::text IN ('admin','super_admin')) THEN
    RETURN true;
  END IF;

  -- ١) مدير النظام: نفس تعريف RLS بالحرف — has_role(auth.uid(), 'admin')،
  -- يعني صف user_roles بـrole='admin' في الشركة الحالية بغض النظر عن custom_role_id.
  IF public.has_role(v_uid, 'admin'::public.app_role) THEN
    RETURN true;
  END IF;

  SELECT count(*) INTO v_rows
  FROM public.user_roles ur
  WHERE ur.user_id = v_uid
    AND ur.tenant_id = v_tenant;
  v_allow_rows := v_rows;

  IF v_rows = 0 THEN
    RAISE EXCEPTION 'M-01: مفيش دور للمستخدم في الشركة الحالية، فمش مسموح تحديد صلاحية المال'
      USING ERRCODE = '42501',
            HINT = 'اربط المستخدم بدور في الشركة من شاشة الصلاحيات.';
  END IF;

  -- دور مخصص مش موجود أو بلا base_role: رفض مفهوم بدل false ساكت.
  IF EXISTS (
    SELECT 1
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    WHERE ur.user_id = v_uid
      AND ur.tenant_id = v_tenant
      AND ur.custom_role_id IS NOT NULL
      AND cr.id IS NULL
  ) THEN
    RAISE EXCEPTION 'M-02: مرجع الدور المخصص مفقود (صف user_roles بيشاور على دور مش موجود)، فمش مسموح تحديد صلاحية المال'
      USING ERRCODE = '42501',
            HINT = 'راجع الدور المخصص للمستخدم من شاشة الصلاحيات.';
  END IF;

  -- ٢) منع صريح على حقول القسم المطلوب بس (مش على القسم التاني). بيغلب استثناء المحاسب.
  IF EXISTS (
    SELECT 1
    FROM public.role_field_permissions rfp
    JOIN public.user_roles ur
      ON ur.user_id = v_uid
     AND ur.tenant_id = v_tenant
     AND rfp.role_id = coalesce(
           ur.custom_role_id,
           -- صف بدور نظامي: الدور الفعلي = الدور المزروع المطابق بالاسم (tenant_id NULL).
           -- لو مفيش مطابق، coalesce بيرجع NULL فمفيش صف سماح = رفض (فشل مغلق).
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.name = CASE ur.role
                     WHEN 'admin'      THEN 'مدير النظام'
                     WHEN 'sales'      THEN 'موظف مبيعات'
                     WHEN 'warehouse'  THEN 'أمين مخزن'
                     WHEN 'accountant' THEN 'محاسب'
                     WHEN 'hr'         THEN 'موارد بشرية'
                   END
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1),
           -- سقوط آمن: الشركة غيّرت اسم الدور المخصص، فالاسم مش لاقي شيء.
           -- نطابق بالـbase_role، وفقط لو فيه مطابق واحد — لو أكتر من واحد
           -- الاختيار هيبقى تخمين، والتخمين في صلاحيات مال أسوأ من الرفض.
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.base_role = ur.role
               AND 1 = (SELECT count(*) FROM public.custom_roles cr3
                         WHERE (cr3.tenant_id = v_tenant OR cr3.tenant_id IS NULL)
                           AND cr3.base_role = ur.role)
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1))
    WHERE (rfp.tenant_id IS NULL OR rfp.tenant_id = v_tenant)
      AND rfp.can_view IS FALSE
      AND rfp.section = _section
      AND rfp.field_name = ANY(
            private.money_field_real(_section) || private.money_field_legacy(_section))
  ) THEN
    RETURN false;
  END IF;

  -- ٣) فحص القسم: **نفس دالة التطبيق** — مصدر واحد للحقيقة.
  --    public.effective_section_permission هي اللي check_section_permission بتناديها،
  --    وهي اللي my_section_access() والواجهة بيقروا منها. البوابة ما بقاش عندها
  --    منطق قسم خاص بيها: بتسأل نفس الدالة.
  --    تعريف البناء: true للمدير بـhas_role · بعدها user_permission_overrides ·
  --    بعدها role_section_permissions بـ(role_id, section) بلا فلتر شركة ·
  --    وfalse لو مفيش custom_role_id · وبتتجاهل role_section_baseline.
  --    فصف بدور نظامي بيرجع false — ده سلوك التطبيق نفسه، والبوابة بتطابقه بالبناء.
  --    حارس تعارض الأدوار باقي قبل النداء: الدالة بتحل صف دور واحد، وتعدد الأدوار
  --    بنتائج متضاربة بيفضل توقف صريح هنا (انحراف مقصود عن التطبيق، مكتوب في الهيدر).
  IF v_allow_rows > 1 THEN
    RAISE EXCEPTION 'مش قادر أحدد صلاحيتك: عندك أكتر من دور في الشركة، راجع الأدوار من شاشة الصلاحيات'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.effective_section_permission(v_uid, v_perm_section, 'view') THEN
    RETURN false;
  END IF;

  -- ٤) فحص القسم عدّى. المحاسب مستثنى من صفوف الحقول بس.
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    WHERE ur.user_id = v_uid
      AND ur.tenant_id = v_tenant
      AND CASE WHEN ur.custom_role_id IS NOT NULL THEN cr.base_role ELSE ur.role END = 'accountant'::public.app_role
  ) INTO v_is_acct;

  IF v_is_acct THEN
    RETURN true;
  END IF;

  -- ٥) أي دور تاني: لازم صف سماح صريح على مجموعة المبالغ.
  RETURN EXISTS (
    SELECT 1
    FROM public.role_field_permissions rfp
    JOIN public.user_roles ur
      ON ur.user_id = v_uid
     AND ur.tenant_id = v_tenant
     AND rfp.role_id = coalesce(
           ur.custom_role_id,
           -- صف بدور نظامي: الدور الفعلي = الدور المزروع المطابق بالاسم (tenant_id NULL).
           -- لو مفيش مطابق، coalesce بيرجع NULL فمفيش صف سماح = رفض (فشل مغلق).
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.name = CASE ur.role
                     WHEN 'admin'      THEN 'مدير النظام'
                     WHEN 'sales'      THEN 'موظف مبيعات'
                     WHEN 'warehouse'  THEN 'أمين مخزن'
                     WHEN 'accountant' THEN 'محاسب'
                     WHEN 'hr'         THEN 'موارد بشرية'
                   END
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1),
           -- سقوط آمن: الشركة غيّرت اسم الدور المخصص، فالاسم مش لاقي شيء.
           -- نطابق بالـbase_role، وفقط لو فيه مطابق واحد — لو أكتر من واحد
           -- الاختيار هيبقى تخمين، والتخمين في صلاحيات مال أسوأ من الرفض.
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.base_role = ur.role
               AND 1 = (SELECT count(*) FROM public.custom_roles cr3
                         WHERE (cr3.tenant_id = v_tenant OR cr3.tenant_id IS NULL)
                           AND cr3.base_role = ur.role)
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1))
    WHERE (rfp.tenant_id IS NULL OR rfp.tenant_id = v_tenant)
      AND rfp.can_view IS TRUE
      AND rfp.section = _section
      AND rfp.field_name = ANY(private.money_field_real(_section))
  );
END;
$$;

REVOKE ALL ON FUNCTION private.can_view_money(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.can_view_money(text) FROM authenticated, anon;
-- ملاحظة: النسخ المسودة السابقة (بمحدِّد واحد بدون قسم) عمرها ما اتطبقت على أي قاعدة،
-- فمفيش حذف لكائن مش في النطاق هنا. لو الاسم private.can_view_invoice_money(uuid)
-- وُجد يومًا في قاعدة نتيجة تجربة يدوية، يتشال يدويًا بأمر منفصل مش جوّه الميجريشن.

-- ٢) الأجسام الأصلية بتغيّر اسمها، وسحب التنفيذ منها (قابل للتشغيل أكتر من مرة).
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('get_unpaid_invoices_summary', ''),
      ('get_dashboard_overview', ''),
      ('get_customer_statement', 'uuid, date, date'),
      ('get_customer_financial_summary', 'uuid'),
      ('get_customer_aging', 'uuid'),
      ('get_customer_health_score', 'uuid'),
      ('get_customer_chart_data', 'uuid'),
      ('get_monthly_sales_decline', '')
    ) AS v(fn, args)
  LOOP
    -- تحصين ضد التطبيق الجزئي: غلاف بعلامة الضابط موجود والدالة الداخلية مش موجودة.
    -- إعادة التسمية في الحالة دي بتـrename الغلاف نفسه، فينادي على نفسه ويرمي
    -- stack depth limit exceeded. بنوقف قبل أي تغيير بدل ما نسمح بالحالة دي.
    IF to_regprocedure(format('public._money_impl_%s(%s)', r.fn, r.args)) IS NULL
       AND to_regprocedure(format('public.%s(%s)', r.fn, r.args)) IS NOT NULL
       AND pg_get_functiondef(format('public.%s(%s)', r.fn, r.args)::regprocedure)
           LIKE '%NAZRA-MONEY-GATE:v1%' THEN
      RAISE EXCEPTION 'GATE_WRAPPER_WITHOUT_IMPL: public.% غلاف شايل علامة الضابط والدالة الداخلية _money_impl_% مش موجودة — التطبيق موقوف قبل أي تغيير', r.fn, r.fn
        USING ERRCODE = '42501';
    END IF;

    IF to_regprocedure(format('public._money_impl_%s(%s)', r.fn, r.args)) IS NULL THEN
      EXECUTE format('ALTER FUNCTION public.%I(%s) RENAME TO %I', r.fn, r.args, '_money_impl_' || r.fn);
    END IF;
    EXECUTE format('REVOKE ALL ON FUNCTION public._money_impl_%I(%s) FROM PUBLIC', r.fn, r.args);
    EXECUTE format('REVOKE ALL ON FUNCTION public._money_impl_%I(%s) FROM authenticated', r.fn, r.args);
    EXECUTE format('REVOKE ALL ON FUNCTION public._money_impl_%I(%s) FROM anon', r.fn, r.args);
  END LOOP;
END $$;

-- ٣) الأغلفة: نفس توقيع ونوع إرجاع الدالة الأصلية، والبوابة أول سطر فيها،
--    والهوية من auth.uid() مش من وسيط.
CREATE OR REPLACE FUNCTION public.get_unpaid_invoices_summary()
RETURNS TABLE(total_unpaid numeric, invoice_count bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('invoices') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY SELECT * FROM public._money_impl_get_unpaid_invoices_summary();
END; $$;
CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_can boolean;
  v_payload jsonb;
BEGIN
  -- NAZRA-MONEY-GATE:v1
  -- اللوحة مش بترفض: مين مالوش سماح على مبالغ اللوحة بياخد الأعداد بس.
  -- الرفض الصريح (M-01 / M-02 / تعارض الأدوار) لسه بيرمي من can_view_money قبل أي قراءة.
  v_can := private.can_view_money('dashboard');
  v_payload := public._money_impl_get_dashboard_overview();
  IF v_can THEN
    RETURN v_payload;
  END IF;
  -- بلا سماح: الرد بيتبني من قايمة سماح صريحة (allowlist) للحقول الآمنة.
  -- أي مفتاح جديد يدخل رد الدالة الداخلية في المستقبل بيتحجب تلقائيًا لحد ما
  -- يتضاف للقايمة دي — مش العكس.
  -- مفتاح في الرد مش في القايمة ومش معروف كمفتاح مبلغ: بيتحجب (فشل مغلق) وبيبان
  -- في اللوج بدل ما يختفي ساكت.
  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(v_payload) AS k
    WHERE k NOT IN ('customers_count','products_count','invoices_count','quotations_count',
                    'current_period_invoices','previous_period_invoices','pending_approvals','error')
      AND NOT EXISTS (
        SELECT 1 FROM unnest(private.money_field_real('dashboard')) AS r
        WHERE r = k OR r LIKE k || '.%')
  ) THEN
    RAISE NOTICE 'GATE_DASHBOARD_UNKNOWN_KEY: مفتاح/مفاتيح في رد اللوحة مش في القايمة الصريحة ومش معروفة كمفتاح مبلغ — اتحجبت، راجعها قبل ما تتضاف';
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'customers_count',          v_payload->'customers_count',
    'products_count',           v_payload->'products_count',
    'invoices_count',           v_payload->'invoices_count',
    'quotations_count',         v_payload->'quotations_count',
    'current_period_invoices',  v_payload->'current_period_invoices',
    'previous_period_invoices', v_payload->'previous_period_invoices',
    'pending_approvals',        v_payload->'pending_approvals',
    'error',                    v_payload->'error'
  )) || jsonb_build_object('money_restricted', true);
END; $$;
CREATE OR REPLACE FUNCTION public.get_customer_statement(_customer_id uuid, _date_from date, _date_to date)
RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, balance_before numeric, balance_after numeric, in_balance boolean, status text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY SELECT * FROM public._money_impl_get_customer_statement(_customer_id, _date_from, _date_to);
END; $$;
CREATE OR REPLACE FUNCTION public.get_customer_financial_summary(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_financial_summary(_customer_id);
END; $$;
CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_aging(_customer_id);
END; $$;
CREATE OR REPLACE FUNCTION public.get_customer_health_score(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_health_score(_customer_id);
END; $$;
CREATE OR REPLACE FUNCTION public.get_customer_chart_data(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('customers') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN public._money_impl_get_customer_chart_data(_customer_id);
END; $$;
CREATE OR REPLACE FUNCTION public.get_monthly_sales_decline()
RETURNS TABLE(customer_id uuid, customer_name text, customer_phone text, recent_sales numeric, previous_sales numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- NAZRA-MONEY-GATE:v1
  IF NOT private.can_view_money('invoices') THEN
    RAISE EXCEPTION 'مش من حقك تشوف مبالغ الفواتير' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY SELECT * FROM public._money_impl_get_monthly_sales_decline();
END; $$;

-- ٤) سحب التنفيذ من PUBLIC و anon و service_role على الثمانية قبل أي منح.
REVOKE ALL ON FUNCTION public.get_unpaid_invoices_summary() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_dashboard_overview() FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_customer_statement(uuid, date, date) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_customer_financial_summary(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_customer_aging(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_customer_health_score(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_customer_chart_data(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.get_monthly_sales_decline() FROM PUBLIC, anon, service_role;

-- ٥) المنح: authenticated للثمانية، و service_role للتلاتة اللي كانت كده بس.
GRANT EXECUTE ON FUNCTION public.get_unpaid_invoices_summary() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_dashboard_overview() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_statement(uuid, date, date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_customer_financial_summary(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_aging(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_health_score(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_chart_data(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_monthly_sales_decline() TO authenticated, service_role;
-- ٦) تقرير أثر قبل التطبيق — أعداد فقط، ما بيفشلش الترحيل.
DO $$
DECLARE
  v_multi int; v_conflict int; v_empty_base int; v_dangling int; v_acct_base int;
BEGIN
  SELECT count(*) INTO v_multi FROM (
    SELECT ur.user_id, ur.tenant_id FROM public.user_roles ur
    GROUP BY ur.user_id, ur.tenant_id HAVING count(*) > 1) m;

  SELECT count(*) INTO v_conflict FROM (
    SELECT ur.user_id, ur.tenant_id
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    GROUP BY ur.user_id, ur.tenant_id
    HAVING count(*) > 1
       AND bool_or(CASE WHEN ur.custom_role_id IS NOT NULL THEN EXISTS (
             SELECT 1 FROM public.role_section_permissions rsp
             WHERE rsp.role_id = ur.custom_role_id AND rsp.section = 'invoices' AND rsp.tenant_id = ur.tenant_id AND rsp.can_view)
           ELSE EXISTS (SELECT 1 FROM public.role_section_baseline rsb WHERE rsb.role = ur.role AND rsb.section = 'invoices' AND rsb.action = 'view') END)
       AND bool_or(CASE WHEN ur.custom_role_id IS NOT NULL THEN NOT EXISTS (
             SELECT 1 FROM public.role_section_permissions rsp
             WHERE rsp.role_id = ur.custom_role_id AND rsp.section = 'invoices' AND rsp.tenant_id = ur.tenant_id AND rsp.can_view)
           ELSE NOT EXISTS (SELECT 1 FROM public.role_section_baseline rsb WHERE rsb.role = ur.role AND rsb.section = 'invoices' AND rsb.action = 'view') END)
  ) c;

  SELECT count(*) INTO v_empty_base FROM public.custom_roles cr WHERE cr.base_role IS NULL;
  SELECT count(*) INTO v_dangling FROM public.user_roles ur
   LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
   WHERE ur.custom_role_id IS NOT NULL AND cr.id IS NULL;
  SELECT count(*) INTO v_acct_base FROM public.user_roles ur
   WHERE ur.custom_role_id IS NULL AND ur.role = 'accountant'::public.app_role
     AND EXISTS (SELECT 1 FROM public.role_section_baseline rsb WHERE rsb.role = ur.role AND rsb.section = 'invoices' AND rsb.action = 'view');

  RAISE NOTICE 'تقرير أثر: مستخدمون بأكتر من صف دور = % · منهم متعارض على invoices = % · أدوار مخصصة بلا base_role = % · صفوف تشاور على دور مفقود = % · محاسبون نظاميون معتمدون على baseline = %',
    v_multi, v_conflict, v_empty_base, v_dangling, v_acct_base;

  DECLARE
    rr record;
  BEGIN
    FOR rr IN
      SELECT row_number() OVER (ORDER BY t.id) AS seq,
             count(ur.id) FILTER (WHERE ur.custom_role_id IS NOT NULL) AS custom_rows,
             count(ur.id) FILTER (WHERE ur.custom_role_id IS NULL)     AS system_rows
      FROM public.tenants t
      LEFT JOIN public.user_roles ur ON ur.tenant_id = t.id
      GROUP BY t.id
    LOOP
      RAISE NOTICE 'أثر شركة #%: إسنادات بدور مخصص = % · إسنادات بدور نظامي = %',
        rr.seq, rr.custom_rows, rr.system_rows;
    END LOOP;
  END;
END $$;

COMMIT;
