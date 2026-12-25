-- 20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql | v10 | sha256 of lines 2..N = 6eb01c81a23c05a2326e596b49b531624d847de7069e260e3496c39df18ee032 | pair: 20261216120000_fiscal_periods_ensure_current_2027_2028.sql v10 | sha256 of lines 2..N = d4e75f613175d7ff1c2dffafff4ccf3ad278000278bef542023529b4033151d5
--
-- رجوع **محاولة مسمّاة**: المشغّل بيسمّي معرّف التشغيل قبل تشغيل الملف، والملف بيرجّع صفوف المحاولة دي بس.
--   • قبل التشغيل، سطر واحد (في نفس القاعدة):
--       insert into private.fiscal_rollback_target (run_id) values ('<run_id>');
--     ولو الهدف مش محدد أو فيه أكتر من سطر، الملف بيرفض وما بيعملش أي حاجة.
--   • بيمسح بس الصفوف المسجلة في private.fiscal_period_seed_log تحت معرّف التشغيل ده.
--   • **الفحص والحذف على نفس الصفوف المقفولة:** الملف بيقفل صفوف المحاولة بـ`select … for update` جوه
--     نفس المعاملة قبل أي فحص، والفحص (البصمة، الملكية، القيود) والحذف على نفس الصفوف المقفولة. مفيش
--     فجوة بين القراءة والمسح.
--   • **حصر التبعيات قبل الحذف (مش journals بس، وقبل أي حذف فعلاً):** الملف بيسأل الكتالوج عن **كل** مفتاح
--     أجنبي من أي جدول في القاعدة بيشاور على public.fiscal_periods، وعن **كل** view و**كل** trigger على
--     الجدول، **قبل** ما يحذف أي صف — والحصر ده هو اللي بيقرر، مش تقرير بعد الحذف. وبيقف في الحالات دي:
--       – أي FK من عمود واحد وعليه صفوف بتشاور على فترات المحاولة (باسم الجدول والعدد).
--       – أي FK بـon delete = CASCADE أو SET NULL أو SET DEFAULT — لأن الحذف ساعتها هيغيّر صفوف في جدول
--         تاني بصمت. الملف ما بيسمحش بده.
--       – أي FK متعدد الأعمدة (ما ينفعش يتحقق منه هنا).
--     وبيسجّل كمان الـviews والـtriggers اللي على الجدول في اللوج، كجزء من نتيجة الحصر.
--   • **الـviews والـtriggers على الجدول:** بتتسجل في اللوج بالاسم قبل الحذف. الـviews ما بتمنعش الحذف؛
--     وأي **trigger بيشتغل على DELETE** → **رفض** بالاسم، لأن أثره على جداول تانية ما ينفعش يتحقق منه هنا
--     (مش بنستنتج سلوك trigger من اسمه). وأي trigger بيرفض الحذف بيرفع استثناءه والمعاملة كلها ترجع.
--   • بيقف ويرمي خطأ (وما بيحذفش أي حاجة) في الحالات دي:
--       – جدول السجل أو جدول التشغيلات أو جدول نتيجة المستأجرين أو جدول الهدف مش موجود.
--       – الهدف مش محدد أو فيه أكتر من سطر، أو معرّف التشغيل مش تابع للميجريشن ده أو اترجع قبل كده.
--       – صف من صفوف المحاولة اتغيّر بعد الزرع: ملكيته (tenant_id)، أو قيم محتواه (الاسم، التواريخ،
--         is_closed، status، created_at، closed_at، closed_by، updated_at)، أو الصف مش موجود.
--       – أي قيد محاسبي مسجل على فترة من فترات المحاولة، أو الـFK مش بيمنع الحذف.
--       – صف سجل ببصمة من الترميز القديم (v1) أو بلا بصمة: النسخة دي ما بتقدرش تتحقق منه.
--       – **نقص صفوف السجل:** عدد صفوف السجل للمحاولة أقل (أو أكتر) من المتوقع المسجل في
--         private.fiscal_period_run_tenant. الرسالة بتسمّي **كل** مستأجر فيه فرق، والعدد المسجل له،
--         وعدد صفوفه في السجل، وسنينه اللي في السجل، والسنين الغايبة عن السجل.
--   • **ما بيحذفش قيود ولا بيقترح حذفها** — بيوقف ويبلّغ.
--   • بيمسح ويعدّ الصفوف الممسوحة فعلًا ويقارن بالمسجل؛ أي فرق = استثناء والمعاملة كلها بترجع.
--   • بيشيل فهرس ux_fiscal_periods_tenant_span بس لو الميجريشن هو اللي عمله (مسجل في جدول التشغيلات).
--   • لو فيه صفوف لمحاولات تانية لسه ما اترجعتش، بيسيبها وبيحتفظ بالكائنات عشان ترجّعها بعدين.
--   • الصفوف اللي معرّف التشغيل بتاعها NULL (صفوف قديمة بلا معرّف) والصفوف اللي معرّفها مش محاولة مسجلة
--     (فترات التريجر) **ما بتتمسحش**، وبتتسجل في اللوج كل واحدة بتصنيفها.
--   • **فترات التريجر المستبعدة من الرجوع، وسجلها القابل للتدقيق:** كل فترة عملها التريجر (صف سجل بمعرّف
--     تشغيل مش موجود في جدول التشغيلات) بتتطبع **قبل** إسقاط جداول السجل، سطر لكل فترة: الشركة، السنة،
--     معرّف الفترة، التواريخ، الحالة، والبصمة المسجلة وقت الزرع. اللوج المطبوع هو السجل الوحيد بعد إسقاط
--     الجداول — احفظه في سجل التشغيل. الملف ما بيحذفهاش وبيعملها استبعاد صريح، مش استنتاج.
-- ===== فترات التريجر (الزرع اللي بيحصل بعد الترحيل) =====
-- كل زرع من التريجر بيسجّل صف تشغيل بنوعه (`kind = 'trigger'`, `attempt_no = NULL`) وصف نتيجة لكل مستأجر،
-- فكل فترة ليها مالك مسجل. **الرجوع ما بيرجّعهاش** (نوعها مختلف) وبيعملها استثناء صريح، وبيطبع كل واحدة
-- بمعرّف التشغيل والشركة والسنة ومعرّف الفترة والتواريخ والحالة والبصمة **قبل** إسقاط جداول السجل.
-- طريقة التعامل معاها لو القرار إنها تتشال (قرار بشري منفصل، مكتوب في سجل التشغيل، وقبل إسقاط السجل):
--   ١) اطبع قائمتها من private.fiscal_period_seed_log مع private.fiscal_period_run حيث kind='trigger'.
--   ٢) اتحقق إن مفيش قيد ولا صف في أي جدول بيشاور عليها (نفس حصر التبعيات اللي الملف بيعمله).
--   ٣) اتأكد إن الصفوف لسه بنفس البصمة المسجلة (private.fiscal_period_fp).
--   ٤) بعد كده بس: احذفها بموافقة بشرية مكتوبة، أو اقفلها بدل ما تحذفها لو محتاج تحتفظ بالتاريخ.
--   ٥) سجّل العملية (مين، إمتى، ليه) — الملف ده ما بيعملهاش ولا بيقترح حذف تلقائي.
--
--   • **تحقق الإسناد قبل أي إسقاط (مانع):** قبل ما يسقط جداول السجل، الملف بيتحقق إن **كل** محاولة لسه
--     مفتوحة عندها تطابق بين: المسجل لها في private.fiscal_period_run_tenant، وعدد صفوف سجلها، وعدد
--     الصفوف الموجودة فعلاً على الجدول؛ وإن مفيش صف سجل بيشاور على فترة مش موجودة؛ وإن كل صف سجل بصمته
--     لسه مطابقة. أي عدم تطابق → **جداول السجل ما بتتسقطش** ورسالة بتسمّي المحاولة والشركة والسنة
--     والفترة. الملف **ما بيفترضش** إن فترة بلا صف سجل بتاعة الترحيل ولا بتاعة التريجر — بيوقف ويبلّغ.
--   • **محاولة خالية من الإضافات بتتقفل صح:** لو المحاولة ما عملتش أي فترة، الملف بيقفلها
--     (`rolled_back_at`) وبيكمّل — عشان ما تفضلش محاولة مفتوحة تمنع إسقاط الكائنات للأبد.
--   • **انتظار القفل محدود:** `lock_timeout = 5s` جوه المعاملة؛ أي انتظار أطول بيرفع رسالة واضحة والمعاملة
--     كلها ترجع (مفيش حذف جزئي).
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.
--
-- ===== معنى الرجوع، وأثره على الشركات الجديدة (مكتوب صريح، مش أثر جانبي مخفي) =====
-- الرجوع بيرجّع النظام لحالة **«مفيش فترات أوتوماتيك للشركات الجديدة»**: بيشيل التريجر
-- trg_tenants_seed_fiscal_periods والدوال المساعدة (وبيسيب أو بيسقط الفهرس حسب سجل التشغيل)، وبيحذف
-- فترات المحاولة المسمّاة بس. ده **جزء من معنى الرجوع** مش أثر عرَضي: بعد الرجوع أي شركة بتتعمل مش
-- هتاخد 2027/2028، وأول ترحيل قيد ليها في 2027 هيفشل بـ«لا توجد فترة محاسبية مفتوحة للتاريخ» لحد ما
-- حد يعمل خطوة تانية.
--
-- **بعد الرجوع لازم خطوة تانية، وهي مش اختيارية:**
--   (أ) إعادة تطبيق الميجريشن — المسار المفضّل: نفس الملف تاني. بيرجّع التريجر، وبيضمن 2027/2028 لكل
--       الشركات الموجودة وقتها بما فيها اللي اتعملت بعد الرجوع، وما بيعملش صف مكرر (الضمان بيتخطى
--       السنة المغطاة).
--   (ب) أو خطوة يدوية موثّقة، لو القرار إن التريجر مايرجعش: قبل إنشاء أي شركة جديدة، المشغّل بيدخل
--       فترات 2027 و2028 لنفس الشركة بنفس الاسم والتواريخ (1 يناير → 31 ديسمبر، is_closed = false)،
--       والخطوة بتتكتب في سجل التشغيل بوقتها وبمين عملها.
-- ما ينفعش تسيب النظام بعد الرجوع من غير واحدة من الاتنين.
--
-- **أثر توقف الزرع على المحاسبة:** شركة من غير فترة مفتوحة تغطي تاريخ القيد **ما بتقدرش ترحّل أي قيد**
-- في الفترة دي — الترحيل بيرفع «لا توجد فترة محاسبية مفتوحة للتاريخ». يعني التوقف مش أثر شكلي: هو منع
-- ترحيل حقيقي للشركة دي لحد ما فتراتها تتظبط. و**إعادة الزرع قرار منفصل** بيدخله محمد (أو المشغّل
-- بموافقة مكتوبة)، مش خطوة تلقائية في الملف ده، وبتتكتب في سجل التشغيل بوقتها وبمين عملها.
--
-- ===== لو احتجت ترجّع تاني بعد ما الكائنات اتشالت (إعادة تهيئة، خطوة بخطوة) =====
-- الرجوع بيسقط private.fiscal_rollback_target و private.fiscal_period_seed_log و
-- private.fiscal_period_run و private.fiscal_period_run_tenant لما مفيش محاولات تانية. بعد كده مفيش سجل،
-- وأي محاولة رجوع تانية بترفض (وده الصح: مفيش حاجة تتأكد منها). المسار الموثّق:
--   ١) أعد تطبيق الميجريشن: هو اللي بيعيد إنشاء الجداول الأربعة (create table if not exists) وبيبدأ
--      محاولة جديدة برقم 1. تاريخ المحاولات القديم ضاع مع الجدول — ده معروف ومقصود، والسجل التاريخي
--      بيبقى في سجل التشغيل البشري مش في القاعدة.
--   ٢) خد نسخة نصية كاملة من public.fiscal_periods قبل التطبيق التاني (نفس خطوة ما قبل التطبيق).
--   ٣) لو حبيت ترجّع المحاولة الجديدة: سطر واحد في نفس القاعدة:
--        insert into private.fiscal_rollback_target (run_id) values ('<run_id>');
--      وبعدها شغّل الملف ده.
--   ٤) ما تحاولش تعيد بناء سجل قديم — مفيش مسار لإعادة البناء من شكل الصفوف (شوف تحت).
--
-- ===== لو جدول السجل مش موجود: وقف آمن — مفيش استنتاج ومفيش إعادة بناء =====
-- الملف بيرفض ويرجع المعاملة قبل أي حذف أو إسقاط. الحالة بعد الرفض: الفترات موجودة زي ما هي،
-- والتريجر والدوال شغالين، ومفيش صف واحد اتمسح.
--
-- **ما تحاولش تعيد بناء السجل من شكل الصفوف ولا من أوقاتها.** الشكل والتوقيت ما بيثبتوش نسبة صف
-- لمحاولة معينة: صفوف الميجريشن وصفوف التريجر ليهم نفس الشكل بالظبط، وأي فترة سنوية قديمة بتشبههم.
-- أي إعادة بناء بالطريقة دي معناها قرار حذف مبني على استنتاج. الملف ده ما بيقدّمش دليل إعادة بناء،
-- وما بيعتبرش تطابق العدد دليل على تطابق الصفوف. ونفس المبدأ في نقص الصفوف: «الناقص» بيتحدد من سجل
-- التشغيل (run_tenant) والصفوف الموجودة، **مش** من استنتاج ملكية صف من شكله.
--
-- المسارين المقبولين، والاتنين بيحتاجوا مرجع مستقل:
--   (أ) استعادة من مرجع موثوق: نسخة `public.fiscal_periods` الكاملة اللي اتاخدت **قبل** التطبيق (النص
--       المحفوظ وقت التنفيذ) أو نسخة القاعدة. رجّع الحالة من المرجع، وبعدها قرر من جديد.
--   (ب) مطابقة صفوف مستقلة: لو فيه سجل نشر موثوق فيه الصفوف نفسها (dump/backup)، طابق صف بصف مع
--       الصفوف اللي اتسجلت وقت التنفيذ، وبموافقة بشرية مكتوبة. من غير مطابقة مستقلة: مفيش حذف.
--   ولو مفيش مرجع موثوق: **قف وبلّغ**. الحالة الحالية آمنة، وما فيش داعي لأي حذف يدوي.
--
-- ولإزالة الكائنات بس (من غير حذف أي فترة) لما القرار يكون إن الفترات تفضل:
--      drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
--      drop trigger if exists trg_fiscal_periods_no_open_overlap on public.fiscal_periods;
--      drop function if exists private.fiscal_periods_no_open_overlap();
--      drop function if exists private.fiscal_fp_ts(timestamptz);
--      drop function if exists private.fiscal_fp_date(date);
--      drop function if exists private.tenants_seed_fiscal_periods();
--      drop function if exists private.ensure_fiscal_periods(uuid, uuid);
--      drop function if exists private.fiscal_periods_gap(uuid, date, date);
--      drop function if exists private.fiscal_period_fp(uuid);
--      drop function if exists private.fiscal_fp_field(text);
--      drop index if exists public.ux_fiscal_periods_tenant_span;
--
-- ===== ترتيب الأقفال (نفس القاعدة المكتوبة في الميجريشن) =====
--   L0 أقفال الجدول مرة واحدة بالترتيب (public.tenants ثم public.fiscal_periods، share row exclusive)،
--   بحد 5 ثواني ورسالة واضحة؛ ثم L1 صف public.tenants، ثم L1.5 صف الحارس
--   private.fiscal_period_guard (update = نسخة صف جديدة)، ثم L2 قفل استشاري لكل مستأجر،
--   ثم L3 صفوف public.fiscal_periods **تصاعدي على id، صف واحد في المرة**، ثم L4 صفوف journals.
--   الرجوع بياخد L2 لكل مستأجر في المحاولة بترتيب tenant_id تصاعدي، وبعدها L3 تصاعدي على id — مش
--   `where id = any(...) for update` اللي بيسيب الترتيب لخطة التنفيذ. صفوف journals ما بتتقفلش هنا
--   (عدّ قراءة بس). المراجعة ضد مسارات المحاسبة (post_document_atomic، create_journal_for_*،
--   request_period_reopen، resolve_period_reopen، وclosePeriod في التطبيق): كلها بتقفل صف فترة واحد
--   بـid على الأكثر، ومفيش مسار بياخد المفتاح الاستشاري — فمفيش دورة ممكنة مع القفل التصاعدي هنا.
--   التفصيل بالمصادر في هيدر الميجريشن (قسم ترتيب الأقفال).
--   ٥-ب) **الشركات اللي مالهاش صف في سجل التنفيذ:** الرجوع بياخد L1 (صف الشركة، key share) وL2 من
--      `fiscal_period_run_tenant` للمحاولة المسمّاة بس، بترتيب tenant_id تصاعدي. أي شركة برّه المجموعة دي
--      (شركة اتعملت بعد الرجوع والتريجر مشيّال، أو فتراتها من زرع تريجر) **مش بتتقفل ومش بتتمسح** — الرجوع
--      ما بيلمسش ولا صف فترة ليها، فغيابها من مجموعة الأقفال ما بيكسرش الترتيب: مفيش قفل بنمسكه على
--      صفوفها ومفيش قفل بتطلبه علينا. ولو لها صف سجل بنوع trigger، بتتسمّى في الأثر التفصيلي بمعرّف التشغيل.
--
-- ===== البصمة اللي بيتحقق منها =====
-- ترميز v3: طول-بادئة لكل حقل، NULL ليه ترميزه، 'missing' للصف الغائب، وتواريخ وأوقات بتمثيل UTC ثابت
-- (`to_char(... at time zone 'UTC', ...)` و`to_char(date,'YYYY-MM-DD')`) — مش معتمد على DateStyle أو
-- TimeZone في جلسة المشغّل. صفوف المحاولة اللي بصمتها من ترميز أقدم (v1/v2) أو فاضية → الملف بيرفض
-- ويسمّيها، وما بيحاولش يتحقق منها بترميز مختلف.
-- updated_at جوه البصمة، فأي صف اتلمس بعد الزرع (حتى لو رجّع نفس القيم) بيتغيّر updated_at بتاعه →
-- الرجوع بيرفض. ده مقصود: اللمس بعد الزرع قرار بشري.
--
-- ===== تصنيف البنود (تسجيل صريح قبل الحكم) =====
-- مانع — عيب بيفسد بيانات أو بيخلي الرجوع يحذف/يرفض غلط: ثبات البصمة عبر الجلسة؛ تراكب الفترات المفتوحة؛
-- حصر التبعيات قبل الحذف؛ ترتيب الأقفال مع صف الشركة والشركات بلا صف في السجل؛ إسناد فترات التريجر.
-- قابل للتأجيل (وضوح/تشغيل، واتصلح قبل كده): وصف توقيت الفحص؛ فرق العدد والقائمة مع الاسم الفاضي؛
-- ترتيب حجز صف المحاولة مقابل بناء الفهرس؛ إغلاق المحاولة الخالية؛ تفصيل الفترات المتروكة.
-- **lock_timeout مانع** (مش قابل للتأجيل) — اتنفّذ بـ5 ثواني في الملفين برسالة واضحة.
--
-- ===== القياسات المسجلة (محليًا، Postgres 16.2) =====
--   V8-5  جدول تاني فيه صف بيشاور على فترة من المحاولة → رفض بالاسم والعدد؛ FK بـCASCADE → رفض؛
--         جدول فاضي بـNO ACTION → الرجوع نجح.
--   V8-6  محاولة بصفر إضافات اتقفلت (rolled_back_at) والكائنات اتسقطت بعدها صح.
--   V8-7  فترات التريجر اتطبعت بمعرّف التشغيل والشركة والسنة والفترة والتواريخ والبصمة قبل الإسقاط.
--   V7-13 الرجوع بيقفل تصاعدي على id (nowait على أقل id فشل أثناء انتظاره على الأوسط).
--   V8-1  البصمة ثابتة تحت DateStyle/TimeZone مختلفين.
--   V9-3  trigger بيشتغل على DELETE على الجدول → الرجوع رفض قبل أي حذف وسمّاه.
--   V9-4  الحصر (FKs + views + triggers) بقى بيطلع في اللوج **قبل** الحذف مش بعده.
--   V10-1 سطر سجل محذوف صناعيًا لمحاولة لسه مفتوحة (العدّ القديم كان هيطلع صفر كاذب) → الرجوع رفض إسقاط
--         جداول السجل، صفر صفوف اتمسحت، والرسالة سمّت المحاولة والشركة والسنة والفترة.
--   V5-7…V5-13 وV7-2…V7-12: أُعيد قياسها على v9 (رفض بلا محاولة / محاولة غلط / قيد على فترة / صف اتغيّر /
--         نقص سجل / بصمة قديمة / رجوع كامل / رجوع تاني بعد إعادة التهيئة).
--
-- الوسم: النسخة v10 من الملفين (الميجريشن والرجوع)، وبصمة كل ملف في أول سطر فيه، وبصمة الملف التاني
-- معاها — الاتنين على نفس النسخة.

BEGIN;

-- انتظار القفل محدود: أي انتظار أطول من 5 ثواني بيرفع 55P03 والمعاملة كلها ترجع
set local lock_timeout = '5s';

-- L0: أقفال الجدول مرة واحدة بالترتيب (tenants ثم fiscal_periods) وبحد زمني ورسالة واضحة
do $$
begin
  begin
    lock table public.tenants in share row exclusive mode;
    lock table public.fiscal_periods in share row exclusive mode;
  exception
    when lock_not_available then
      raise exception 'rollback refused: could not take the table locks within lock_timeout = % (another transaction holds public.tenants or public.fiscal_periods) — nothing was deleted; rerun when no long transaction holds them', current_setting('lock_timeout');
  end;
end $$;

DO $$
DECLARE
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid;
  _attempt    int;
  _targets    int;
  _ids        uuid[];
  _logged     int;
  _locked     int := 0;
  _lk         int;
  _deleted    int;
  _journals   int;
  _fk_del     "char";
  r_fk        record;
  _ref        bigint;
  _fk_count   int;
  _fk_list    text;
  _views_n    int;
  _views      text;
  _del_trg_n  int;
  _del_trg    text;
  _trg_n      int;
  _trg        text;
  _trigger_detail text;
  _orphan_detail  text;
  _attr_n     int;
  _attr_bad   text;
  _missing_n  int;
  _missing    text;
  _fpbad_n    int;
  _fpbad      text;
  _changed    text;
  _others     int;
  _other_runs text;
  _trigger_rows int;
  _orphans    int;
  _idx        boolean;
  _tenant_rows int;
  _expected   int;
  _short      text;
  _legacy_n   int;
  _legacy     text;
  _tid        uuid;
  _pid        uuid;
BEGIN
  BEGIN
  IF to_regclass('private.fiscal_period_seed_log') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_seed_log is missing — nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run is missing — no attempt recorded; nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run_tenant') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run_tenant is missing — the expected number of periods per tenant cannot be verified, so a short log cannot be named; nothing was deleted. Re-apply the migration (v7) so this table exists before rolling back';
  END IF;
  IF to_regclass('private.fiscal_rollback_target') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_rollback_target is missing — the attempt to roll back is not named; nothing was deleted. Create it and name the attempt: insert into private.fiscal_rollback_target (run_id) values (''<run_id>'');';
  END IF;
  IF to_regprocedure('private.fiscal_period_fp(uuid)') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_fp(uuid) is missing — the content fingerprint cannot be verified; nothing was deleted';
  END IF;
  IF to_regprocedure('private.fiscal_fp_field(text)') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_fp_field(text) is missing — the fingerprint encoding (v2) cannot be recomputed; nothing was deleted';
  END IF;

  SELECT count(*) INTO _targets FROM private.fiscal_rollback_target;
  IF _targets <> 1 THEN
    RAISE EXCEPTION 'rollback refused: name exactly one attempt first — insert into private.fiscal_rollback_target (run_id) values (''<run_id>''); (rows now: %)', _targets;
  END IF;

  SELECT run_id INTO _run FROM private.fiscal_rollback_target LIMIT 1;

  SELECT attempt_no INTO _attempt
    FROM private.fiscal_period_run
   WHERE migration = _label AND run_id = _run AND rolled_back_at IS NULL AND kind = 'migration';
  IF _attempt IS NULL THEN
    RAISE EXCEPTION 'rollback refused: run_id % is not an un-rolled-back migration attempt of % (trigger runs are kind = ''trigger'' and are never rolled back by this file) — nothing was deleted', _run, _label;
  END IF;

  -- L2: قفل استشاري لكل مستأجر في المحاولة، تصاعدي على tenant_id، وقبل أي قراءة يعتمد عليها القفل
  -- (قاعدة الأقفال في الهيدر). القفل ده بيمنع ميجريشن متوازي لنفس المستأجر من إنه يزوّد صف سجل في نص الفحص.
  FOR _tid IN SELECT DISTINCT rt.tenant_id
                FROM private.fiscal_period_run_tenant rt
               WHERE rt.run_id = _run
               ORDER BY 1
  LOOP
    -- L1: صف الشركة (key share) قبل أي قفل تاني — نفس ترتيب مسار التريجر
    PERFORM 1 FROM public.tenants WHERE id = _tid FOR KEY SHARE;
    -- L1.5: صف الحارس (update = نسخة صف جديدة، فبيتعارض مهما كان مستوى العزل)
    IF to_regclass('private.fiscal_period_guard') IS NOT NULL THEN
      UPDATE private.fiscal_period_guard SET tenant_id = tenant_id WHERE tenant_id = _tid;
    END IF;
    -- L2: المفتاح الاستشاري
    PERFORM pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tid::text));
  END LOOP;

  -- بصمات من ترميز قديم: ما بنتحققش منها بترميز تاني — بنسمّيها ونقف
  SELECT count(*), string_agg(z.s, ', ' ORDER BY z.s)
    INTO _legacy_n, _legacy
    FROM (SELECT coalesce(t.slug, l.tenant_id::text) || ' / ' || coalesce(l.year::text, '?')
                 || ' (period ' || l.period_id::text || ')' AS s
            FROM private.fiscal_period_seed_log l
            LEFT JOIN public.tenants t ON t.id = l.tenant_id
           WHERE l.migration = _label AND l.run_id = _run
             AND (l.row_fingerprint IS NULL OR l.row_fingerprint NOT LIKE 'v3:%')) z;
  IF _legacy_n > 0 THEN
    RAISE EXCEPTION 'rollback refused: % period(s) of attempt % were logged with an older fingerprint scheme (not v3) and this version cannot verify them: % — nothing was deleted; a human decides', _legacy_n, _attempt, _legacy;
  END IF;

  -- «المتوقع» من سجل التشغيل، مش من شكل الصفوف
  SELECT count(*), coalesce(sum(periods_created), 0)
    INTO _tenant_rows, _expected
    FROM private.fiscal_period_run_tenant WHERE run_id = _run;
  IF _tenant_rows = 0 THEN
    RAISE EXCEPTION 'rollback refused: attempt % of % has no per-tenant record in private.fiscal_period_run_tenant — the expected number of periods cannot be verified, so a short log cannot be named; nothing was deleted. A human decides', _attempt, _label;
  END IF;

  SELECT count(*) INTO _logged
    FROM private.fiscal_period_seed_log
   WHERE migration = _label AND run_id = _run;

  IF _logged <> _expected THEN
    WITH per AS (
      SELECT rt.tenant_id, coalesce(rt.slug, rt.tenant_id::text) AS slug,
             rt.periods_created AS rec,
             count(l.period_id) AS logged,
             array_remove(array_agg(l.year ORDER BY l.year), NULL) AS years
        FROM private.fiscal_period_run_tenant rt
        LEFT JOIN private.fiscal_period_seed_log l
               ON l.migration = _label AND l.run_id = rt.run_id AND l.tenant_id = rt.tenant_id
       WHERE rt.run_id = _run
       GROUP BY rt.tenant_id, rt.slug, rt.periods_created
      HAVING count(l.period_id) <> rt.periods_created
    ), named AS (
      SELECT per.*,
             coalesce((SELECT string_agg(u.y::text, ',' ORDER BY u.y)
                         FROM unnest(array[2027, 2028]) AS u(y)
                        WHERE NOT (u.y = ANY (per.years))), 'مفيش') AS absent
        FROM per
    )
    SELECT string_agg(named.slug || ': المسجل في التشغيل ' || named.rec::text
                      || '، صفوف السجل ' || named.logged::text
                      || '، سنين في السجل ' || coalesce(array_to_string(named.years, ','), 'مفيش')
                      || '، سنين غايبة عن السجل ' || named.absent, ' | ' ORDER BY named.slug)
      INTO _short
      FROM named;

    RAISE EXCEPTION 'rollback refused: seed-log rows for attempt % (%) do not match the per-tenant record (expected %): % — nothing was deleted; a human decides (this file does not infer which row belongs to which attempt from its shape or timing)', _attempt, _logged, _expected, coalesce(_short, '(no per-tenant detail)');
  END IF;

  SELECT array_agg(period_id ORDER BY period_id) INTO _ids
    FROM private.fiscal_period_seed_log
   WHERE migration = _label AND run_id = _run;

  IF _ids IS NULL THEN
    UPDATE private.fiscal_period_run SET rolled_back_at = now() WHERE run_id = _run;
    RAISE NOTICE 'rollback: attempt % created no period(s) — nothing to delete for it, and the attempt is now closed (rolled_back_at set)', _attempt;
  ELSE
    -- L3: قفل الصفوف المقصودة واحد واحد، تصاعدي على id، جوه نفس المعاملة قبل أي فحص
    FOR _pid IN SELECT unnest(_ids) ORDER BY 1
    LOOP
      PERFORM 1 FROM public.fiscal_periods WHERE id = _pid FOR UPDATE;
      GET DIAGNOSTICS _lk = ROW_COUNT;
      IF _lk <> 1 THEN
        RAISE EXCEPTION 'rollback refused: period % logged for attempt % is not in public.fiscal_periods any more — nothing was deleted; a human decides', _pid, _attempt;
      END IF;
      _locked := _locked + _lk;
    END LOOP;

    SELECT string_agg(coalesce(t.slug, l.tenant_id::text) || ' / ' || l.year::text
                      || ' -> ' || coalesce(fp.name, '(الصف مش موجود)')
                      || ' (' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?') || ')'
                      || case when fp.id is null then ' [الصف مش موجود]'
                              when fp.tenant_id is distinct from l.tenant_id
                                then ' [نقل لمستأجر تاني: ' || coalesce(fp.tenant_id::text, 'NULL') || ']'
                              when fp.created_at is distinct from l.period_created_at
                                then ' [created_at اتغيّر]'
                              else ' [قيم الصف اتغيّرت]' end, ', ')
      INTO _changed
      FROM private.fiscal_period_seed_log l
      LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
      LEFT JOIN public.tenants t ON t.id = l.tenant_id
     WHERE l.migration = _label AND l.run_id = _run
       AND (fp.id IS NULL
            OR fp.tenant_id   IS DISTINCT FROM l.tenant_id
            OR fp.created_at  IS DISTINCT FROM l.period_created_at
            OR l.row_fingerprint IS DISTINCT FROM private.fiscal_period_fp(fp.id));

    IF _changed IS NOT NULL THEN
      RAISE EXCEPTION 'rollback refused: period(s) from attempt % no longer match the values recorded at insert time (ownership / content fingerprint): % — human decision needed; nothing was deleted', _attempt, _changed;
    END IF;

    -- حصر كل التبعيات: كل FK من أي جدول في القاعدة بيشاور على public.fiscal_periods
    _fk_count := 0;
    _fk_list  := NULL;
    FOR r_fk IN
      SELECT c.conname,
             c.conrelid::regclass AS tbl,
             a.attname            AS col,
             c.confdeltype,
             (SELECT count(*) FROM pg_attribute a2
               WHERE a2.attrelid = c.conrelid AND a2.attnum = any(c.conkey)) AS ncols
        FROM pg_constraint c
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = any(c.conkey)
       WHERE c.contype = 'f'
         AND c.confrelid = 'public.fiscal_periods'::regclass
       ORDER BY 1
    LOOP
      _fk_count := _fk_count + 1;
      _fk_list  := coalesce(_fk_list || '; ', '') || r_fk.tbl || '(' || r_fk.col || ') on delete ' || r_fk.confdeltype::text;

      IF r_fk.ncols <> 1 THEN
        RAISE EXCEPTION 'rollback refused: foreign key % on % is multi-column and cannot be verified here — nothing was deleted; a human decides', r_fk.conname, r_fk.tbl;
      END IF;
      IF r_fk.confdeltype IN ('c', 'n', 'd') THEN
        RAISE EXCEPTION 'rollback refused: foreign key % on %.% has on-delete = % — deleting a period would silently change rows in another table (cascade / set null / set default); nothing was deleted', r_fk.conname, r_fk.tbl, r_fk.col, r_fk.confdeltype::text;
      END IF;

      EXECUTE format('SELECT count(*) FROM %s WHERE %I = ANY($1)', r_fk.tbl, r_fk.col) INTO _ref USING _ids;
      IF _ref > 0 THEN
        RAISE EXCEPTION 'rollback refused: % row(s) in %.% reference period(s) created by attempt % — stopping and reporting; this file deletes no rows outside public.fiscal_periods and nothing was deleted', _ref, r_fk.tbl, r_fk.col, _attempt;
      END IF;
    END LOOP;

    IF _fk_count = 0 THEN
      RAISE EXCEPTION 'rollback refused: no foreign key references public.fiscal_periods at all — that is not the expected shape (journals.fiscal_period_id must reference it); nothing was deleted; a human decides';
    END IF;
    RAISE NOTICE 'rollback: dependency inventory — % foreign key(s) referencing public.fiscal_periods: %', _fk_count, _fk_list;

    -- حصر كامل قبل أي حذف: الـviews والـtriggers وآثار DELETE triggers — والقرار عليهم
    SELECT count(*), string_agg(DISTINCT v.relname, ', ')
      INTO _views_n, _views
      FROM pg_depend d
      JOIN pg_rewrite rw ON rw.oid = d.objid
      JOIN pg_class v ON v.oid = rw.ev_class
     WHERE d.refobjid = 'public.fiscal_periods'::regclass
       AND v.relkind IN ('v', 'm')
       AND v.oid <> 'public.fiscal_periods'::regclass;

    SELECT count(*), string_agg(tgname, ', ')
      INTO _trg_n, _trg
      FROM pg_trigger
     WHERE tgrelid = 'public.fiscal_periods'::regclass AND NOT tgisinternal;

    RAISE NOTICE 'rollback: dependency inventory (before delete) — % foreign key(s): %; % view(s): %; % trigger(s): %',
      _fk_count, coalesce(_fk_list, '-'), coalesce(_views_n, 0), coalesce(_views, '-'), coalesce(_trg_n, 0), coalesce(_trg, '-');

    -- أي trigger بيشتغل على DELETE ممكن يغيّر/يحذف صفوف في جداول تانية — مش بنستنتج سلوكه، بنرفض ونسمّيه
    SELECT count(*), string_agg(tgname, ', ')
      INTO _del_trg_n, _del_trg
      FROM pg_trigger
     WHERE tgrelid = 'public.fiscal_periods'::regclass
       AND NOT tgisinternal
       AND (tgtype & 8) = 8;      -- bit 8 = DELETE
    IF coalesce(_del_trg_n, 0) > 0 THEN
      RAISE EXCEPTION 'rollback refused: % DELETE trigger(s) exist on public.fiscal_periods (%) — their effect on other tables cannot be verified here, so deleting a period could change data outside this table; nothing was deleted; a human decides', _del_trg_n, _del_trg;
    END IF;

    DELETE FROM public.fiscal_periods WHERE id = ANY(_ids);
    GET DIAGNOSTICS _deleted = ROW_COUNT;
    IF _deleted <> _logged THEN
      RAISE EXCEPTION 'rollback: % period(s) logged for attempt % but % deleted — mismatch, whole transaction rolled back', _logged, _attempt, _deleted;
    END IF;

    UPDATE private.fiscal_period_run SET rolled_back_at = now() WHERE run_id = _run;
    RAISE NOTICE 'rollback: attempt % rolled back — deleted % period(s) (logged %, locked %)', _attempt, _deleted, _logged, _locked;
  END IF;

  -- تصنيف اللي فاضل: محاولات تانية / صفوف التريجر / صفوف قديمة بلا معرّف
  SELECT count(*), string_agg(DISTINCT l.run_id::text, ', ')
    INTO _others, _other_runs
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND EXISTS (SELECT 1 FROM private.fiscal_period_run r
                  WHERE r.run_id = l.run_id AND r.rolled_back_at IS NULL AND r.kind = 'migration');

  SELECT count(*), string_agg(z.line, ' | ' ORDER BY z.line)
    INTO _trigger_rows, _trigger_detail
    FROM (SELECT 'run ' || l.run_id::text || ' / ' || coalesce(t.slug, l.tenant_id::text) || ' / سنة ' || coalesce(l.year::text, '?')
                 || ' / period ' || l.period_id::text
                 || ' / ' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?')
                 || ' / ' || coalesce(fp.status, '?')
                 || CASE WHEN coalesce(fp.is_closed, false) THEN ' (is_closed)' ELSE '' END
                 || ' / fp ' || coalesce(l.row_fingerprint, '(بلا بصمة)') AS line
            FROM private.fiscal_period_seed_log l
            LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
            LEFT JOIN public.tenants t ON t.id = l.tenant_id
           WHERE l.migration = _label
             AND l.run_id IS DISTINCT FROM _run
             AND l.run_id IS NOT NULL
             AND (EXISTS (SELECT 1 FROM private.fiscal_period_run r
                           WHERE r.run_id = l.run_id AND r.kind = 'trigger')
                  OR NOT EXISTS (SELECT 1 FROM private.fiscal_period_run r2 WHERE r2.run_id = l.run_id))) z;

  SELECT count(*), string_agg(z.line, ' | ' ORDER BY z.line)
    INTO _orphans, _orphan_detail
    FROM (SELECT coalesce(t.slug, l.tenant_id::text) || ' / سنة ' || coalesce(l.year::text, '?')
                 || ' / period ' || l.period_id::text
                 || ' / ' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?')
                 || ' / fp ' || coalesce(l.row_fingerprint, '(بلا بصمة)') AS line
            FROM private.fiscal_period_seed_log l
            LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
            LEFT JOIN public.tenants t ON t.id = l.tenant_id
           WHERE l.migration = _label
             AND l.run_id IS DISTINCT FROM _run
             AND l.run_id IS NULL) z;

  IF _trigger_rows > 0 THEN
    RAISE NOTICE 'rollback: % period(s) created by the tenant trigger are left in place (excluded from this rollback, not inferred) — audit lines: %', _trigger_rows, _trigger_detail;
  END IF;
  IF _orphans > 0 THEN
    RAISE NOTICE 'rollback: % row(s) under this label have no run id (old rows without an attempt identifier) — left in place, not attributed to any attempt; audit lines: %', _orphans, _orphan_detail;
  END IF;



  -- ===== تحقق الإسناد قبل أي إسقاط =====
  -- كل محاولة لسه مفتوحة (kind = migration) لازم: المسجل لها في سجل التشغيل = صفوف سجلها = صفوف موجودة
  -- فعلاً على الجدول. أي فرق = وقف، من غير أي تخمين لملكية صف من شكله أو من توقيته.
  SELECT count(*), string_agg(z.line, ' | ' ORDER BY z.line)
    INTO _attr_n, _attr_bad
    FROM (SELECT 'run ' || r.run_id::text || ' (kind=' || r.kind || ')'
                 || ': المسجل ' || coalesce(rt.rec, 0)::text
                 || '، صفوف السجل ' || coalesce(l.logged, 0)::text
                 || '، موجود على الجدول ' || coalesce(l.present, 0)::text AS line
            FROM private.fiscal_period_run r
            LEFT JOIN (SELECT run_id, sum(periods_created) AS rec
                         FROM private.fiscal_period_run_tenant GROUP BY run_id) rt ON rt.run_id = r.run_id
            LEFT JOIN (SELECT sl.run_id, count(*) AS logged, count(fp.id) AS present
                         FROM private.fiscal_period_seed_log sl
                         LEFT JOIN public.fiscal_periods fp ON fp.id = sl.period_id
                        GROUP BY sl.run_id) l ON l.run_id = r.run_id
           WHERE r.rolled_back_at IS NULL
             AND (coalesce(rt.rec, 0) <> coalesce(l.logged, 0)
                  OR coalesce(l.logged, 0) <> coalesce(l.present, 0))) z;

  -- صفوف سجل بتشاور على فترات مش موجودة على الجدول (غير المحاولة اللي اترجعت للتو)
  SELECT count(*), string_agg(coalesce(t.slug, l.tenant_id::text) || ' / سنة ' || coalesce(l.year::text, '?')
                              || ' / period ' || l.period_id::text, ' | ' ORDER BY l.period_id)
    INTO _missing_n, _missing
    FROM private.fiscal_period_seed_log l
    LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
    LEFT JOIN public.tenants t ON t.id = l.tenant_id
   WHERE l.migration = _label AND l.run_id IS DISTINCT FROM _run AND fp.id IS NULL;

  -- صفوف سجل ما ينفعش نتحقق من بصمتها (ترميز أقدم أو بصمة مختلفة)
  SELECT count(*), string_agg(coalesce(t.slug, l.tenant_id::text) || ' / سنة ' || coalesce(l.year::text, '?')
                              || ' / period ' || l.period_id::text
                              || CASE WHEN l.row_fingerprint IS NULL OR l.row_fingerprint NOT LIKE 'v3:%'
                                      THEN ' [بصمة بترميز أقدم]' ELSE ' [بصمة مختلفة]' END, ' | ' ORDER BY l.period_id)
    INTO _fpbad_n, _fpbad
    FROM private.fiscal_period_seed_log l
    JOIN public.fiscal_periods fp ON fp.id = l.period_id
    LEFT JOIN public.tenants t ON t.id = l.tenant_id
   WHERE l.migration = _label AND l.run_id IS DISTINCT FROM _run
     AND (l.row_fingerprint IS NULL
          OR l.row_fingerprint NOT LIKE 'v3:%'
          OR l.row_fingerprint IS DISTINCT FROM private.fiscal_period_fp(fp.id));

  IF _others > 0 THEN
    RAISE NOTICE 'rollback: % period(s) from other un-rolled-back attempts remain (%), so the objects and tables are kept — name the next attempt and run this file again', _others, _other_runs;
  ELSIF _attr_n > 0 OR _missing_n > 0 OR _fpbad_n > 0 THEN
    RAISE EXCEPTION 'rollback refused: the log tables were NOT dropped, and nothing outside public.fiscal_periods was touched — the log does not fully account for the periods on the table, so dropping it would leave periods with no attribution: % run(s) with a mismatch [%]; % log row(s) pointing at a missing period [%]; % log row(s) that cannot be verified [%]. This file attributes nothing by row shape or timing; a human decides',
      coalesce(_attr_n, 0), coalesce(_attr_bad, '-'), coalesce(_missing_n, 0), coalesce(_missing, '-'), coalesce(_fpbad_n, 0), coalesce(_fpbad, '-');
  ELSE
    SELECT bool_or(created_unique_index) INTO _idx FROM private.fiscal_period_run WHERE migration = _label;
    IF coalesce(_idx, false) THEN
      EXECUTE 'drop index if exists public.ux_fiscal_periods_tenant_span';
    END IF;
    EXECUTE 'drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants';
    EXECUTE 'drop function if exists private.tenants_seed_fiscal_periods()';
    EXECUTE 'drop function if exists private.ensure_fiscal_periods(uuid, uuid)';
    EXECUTE 'drop function if exists private.ensure_fiscal_periods(uuid)';
    EXECUTE 'drop function if exists private.fiscal_periods_gap(uuid, date, date)';
    EXECUTE 'drop function if exists private.fiscal_period_fp(uuid)';
    EXECUTE 'drop function if exists private.fiscal_fp_ts(timestamptz)';
    EXECUTE 'drop function if exists private.fiscal_fp_date(date)';
    EXECUTE 'drop function if exists private.fiscal_fp_field(text)';
    EXECUTE 'drop trigger if exists trg_fiscal_periods_no_open_overlap on public.fiscal_periods';
    EXECUTE 'drop function if exists private.fiscal_periods_no_open_overlap()';
    EXECUTE 'drop table if exists private.fiscal_period_guard';
    EXECUTE 'drop table if exists private.fiscal_rollback_target';
    EXECUTE 'drop table if exists private.fiscal_period_run_tenant';
    EXECUTE 'drop table if exists private.fiscal_period_seed_log';
    EXECUTE 'drop table if exists private.fiscal_period_run';
    RAISE NOTICE 'rollback: objects dropped — the system is back to "no automatic periods for new companies"; re-apply the migration or run the documented manual step before creating a new company (see the header)';
  END IF;
  EXCEPTION
    WHEN lock_not_available THEN
      RAISE EXCEPTION 'rollback refused: timed out waiting for a lock (lock_timeout = %) — nothing was deleted, the whole transaction rolled back; retry when no long transaction holds the periods or the tenants rows', current_setting('lock_timeout');
  END;
END $$;

COMMIT;
