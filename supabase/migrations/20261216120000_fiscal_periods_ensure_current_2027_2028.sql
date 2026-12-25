-- 20261216120000_fiscal_periods_ensure_current_2027_2028.sql | v10 | sha256 of lines 2..N = d4e75f613175d7ff1c2dffafff4ccf3ad278000278bef542023529b4033151d5 | pair: 20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql v10 | sha256 of lines 2..N = 6eb01c81a23c05a2326e596b49b531624d847de7069e260e3496c39df18ee032
--
-- الغرض: فترات السنة المالية 2027 و2028 مش موجودة على القاعدة، وأول ترحيل قيد في يناير 2027 بيقع
-- («لا توجد فترة محاسبية مفتوحة للتاريخ»).
--
-- **مواعيد (وصف، مش موعد تنفيذ):** ١ يناير ٢٠٢٧ = تاريخ جاهزية الفترة (الفترة لازم تكون جاهزة قبله)،
-- و١ فبراير ٢٠٢٧ = الإطلاق المبلّغ. الملف ده ما بيحدّدش موعد تنفيذ، وما بيعتمدش على تاريخ النهارده.
--
-- **النطاق (قرار): 2027 و2028 بس.** السنة 2025 والسنة 2026 خارج نطاق الملف: مش بيفتحهم ولا بيقفلهم
-- ولا بيتحقق منهم. الملف ما بيزرعش أي سنة تانية، وما بيحاولش يغطي «النهارده».
--
-- **قرار الشركات الجديدة:** التريجر بيزرع 2027 و2028 وقت إنشاء الشركة، و**فشل الزرع بيوقف إنشاء
-- الشركة**. السبب: شركة من غير فترة مفتوحة شركة مش قابلة للاستخدام، وإنشاء شركة ناقصة أسوأ من فشل
-- واضح وقت الإنشاء. (مذكرة القرار مرفقة مع الحزمة.)
--
-- التغطية: لكل مستأجر، السنة 2027 والسنة 2028 لازم تكون مغطاة بالكامل بفترات **مفتوحة**.
--   • التغطية بتُحسب باتحاد الفترات المفتوحة، مش بشرط صف سنوي واحد: فترة سنوية واحدة (1 يناير → 31
--     ديسمبر) أو فترات متجاورة تغطي السنة = تغطية كاملة، وما بيتعملش أي صف جديد.
--   • «مفتوحة» = status = 'open' **و** coalesce(is_closed,false) = false (الاتنين مع بعض).
--   • صفوف بـ tenant_id = NULL **مش تغطية لأي مستأجر** وما بتتحسبش أبدًا.
--   • الفحص المسبق بيمسح **كل** الشركات و**كل** سنة من 2027/2028 قبل أي كتابة، ولو فيه شركة عندها
--     فجوة وفي نفس الوقت فترات موجودة في السنة دي، الملف بيوقف **قبل** إنشاء أي حاجة وبيسمّي **كل**
--     الشركات دي في رسالة واحدة (مش أول واحدة بس)، ومعاها أول تاريخ مش مغطى والفترات الموجودة.
--     الشركة اللي عندها فجوة ومفيش أي فترة في السنة دي مش مشكلة: دي بالظبط اللي الملف بيزرعها.
--     فحص تاني جوه كل مستأجر بيفضل موجود كشبكة أمان لو الحالة اتغيرت بعد الفحص المسبق.
--
-- ===== قسم المشغّل: لو الملف وقف =====
-- الملف معاملة واحدة: لو وقف، **مفيش أي صف اتعمل ومفيش فهرس اتعمل** — القاعدة زي ما كانت.
--   ١) اقرأ الرسالة: بتقول كل شركة/سنة عندها مشكلة، وأول تاريخ مش مغطى، والفترات الموجودة.
--   ٢) لكل شركة من دول، قرار بشري واحد من التلاتة: **تفتح** الفترة المقفولة، أو **تمدّد** فترة موجودة
--      تغطي الجزء الناقص، أو **تقسّم** الفترة لفترات متجاورة تغطي السنة كلها.
--   ٣) أعد تشغيل نفس الملف. لو التغطية بقت كاملة، الملف بيكمّل من غير ما يعمل صف مكرر.
--   ٤) ما تحاولش تلفّ على الفحص بتعديل تواريخ صفوف موجودة بشكل يدوي غير موثّق؛ التعديل ده بيمسح
--      تغطية شركة تانية ممكن تكون بتعتمد عليه.
--   ٥) لو السبب خطأ في الـFK أو تكرار مطابق الحدود، الرسالة بتقول كده، والقرار كمان بشري.
--
-- منع التكرار المطابق الحدود: فهرس فريد على (tenant_id, start_date, end_date) where tenant_id is not
-- null — يعني نفس البداية ونفس النهاية لنفس المستأجر ممنوعة، والتداخل غير المطابق مش ممنوع بالفهرس
-- (التداخل بيتعامل معاه فحص التغطية). الفهرس بيتعمل هنا بعد فحص التعريف، مش بالاسم.
--
-- ===== الفهرس الفريد: معناه بالظبط، وأثره =====
-- بيمنع حاجة واحدة بس: **تكرار الحدود** — صفين لنفس المستأجر بنفس start_date ونفس end_date.
--   • مش بيمنع التداخل بغير تطابق الحدود (فترة 1 يناير..30 يونيو مع 1 مارس..31 ديسمبر مسموحة
--     بالفهرس)، ومش بيمنع تكرار صفوف tenant_id = NULL (شرط الفهرس بيستثنيهم).
--   • قفله: `create unique index` العادي بياخد SHARE على الجدول طول البناء. SHARE بيتعارض مع ROW
--     EXCLUSIVE (الكتابة) وما بيتعارضش مع ROW SHARE — وفحص المفتاح المرجعي **لوحده** (اللي بياخده
--     إدخال أو تعديل قيد في journals على fiscal_periods) بياخد ROW SHARE على الجدول وKEY SHARE على
--     الصفوف، فقفل البناء ما بيتعارضش مع قفل التحقق المرجعي لوحده. اللي بيتعارض ويتستنى: الكتابة.
--   • الأثر على **الكتابة المباشرة** على جدول الفترات (أي insert/update/delete على
--     public.fiscal_periods من التطبيق أو من الدوال)، بالظبط:
--       ١) طول بناء الفهرس: الكتابة بتستنى (جدول بعشرات الصفوف = أجزاء من الثانية).
--       ٢) بعده: أي إدخال صف تاني بنفس (tenant_id, start_date, end_date) بيرجع خطأ 23505
--          unique_violation — يعني كتابة كانت بتنجح قبل الفهرس (صف مكرر) هتفشل بعده. ده مقصود.
--       ٣) أي كود بيعمل upsert بـ`on conflict (tenant_id, start_date, end_date)` بقى عنده هدف صالح
--          للفهرس؛ الكود اللي مش بيحدد هدف ما اتغيرش.
--       ٤) تكلفة كتابة ومساحة إضافية صغيرة على الجدول.
--   • `create index concurrently` **ما ينفعش** جوه معاملة، فما ينفعش جوه ميجريشن بيتنفذ في معاملة
--     واحدة؛ وكمان بيسيب فهرس غير صالح لو فشل. البديل لو الجدول كبير: بناء الفهرس `concurrently` كخطوة
--     DBA منفصلة بره الميجريشن، وبعدها الميجريشن بيفحص تعريفه وبيستخدمه من غير بناء.
--   • لو فيه تكرار موجود قبل البناء: الملف بيوقف قبل البناء وبيسمّي كل التكرارات (مفيش حاجة بتتعمل).
--     لو حد أدخل تكرار أثناء البناء: البناء بيفشل → المعاملة كلها بترجع.
--
-- ===== ترتيب الأقفال (قاعدة واحدة للملفين) =====
-- ترتيب واحد كلي، من الأعلى للأدنى، وهو الوحيد المسموح في الميجريشن والرجوع:
--   L0  أقفال الجدول مرة واحدة وبالترتيب: public.tenants ثم public.fiscal_periods (share row exclusive)،
--       بحد زمني 5 ثواني ورسالة واضحة لو فيه قفل معطّل. الملفين بياخدوها قبل أي حاجة تانية.
--   L1  صف public.tenants: صاحب المعاملة اللي بيعمل insert للشركة بيمسك الصف الجديد قبل التريجر.
--   L1.5 صف الحارس private.fiscal_period_guard(tenant_id) — قفل صف موجود مسبقًا، بيتعارض مهما كان
--       مستوى العزل؛ التريجر بياخده قبل المفتاح الاستشاري، وensure_fiscal_periods والرجوع بنفس الترتيب.
--   L2  قفل استشاري واحد لكل مستأجر: pg_advisory_xact_lock(hashtext('fiscal_periods:' || tenant_id)).
--   L3  صفوف public.fiscal_periods: تُقفل **بترتيب تصاعدي على id، صف واحد في المرة**.
--   L4  صفوف public.journals: ترتيب تصاعدي على id. الملفين ما بيقفلوش صفوف journals أصلًا (عدّ قراءة بس).
-- القواعد:
--   ١) ممنوع تمسك L2 أو L3 لمستأجر وتطلب L2 أو L3 لمستأجر تاني. الملف بيمشي على المستأجرين واحد
--      واحد بترتيب tenant_id تصاعدي، فالرجوع والزرع بياخدوا نفس الترتيب لو اشتغلوا في نفس الوقت.
--      **L1 قبل L2 في كل مسار:** الدالة بتاخد `for key share` على صف الشركة **قبل** المفتاح الاستشاري
--      (والرجوع بيعمل نفس الحاجة)، فمسار التمرير على المستأجرين القدام بقى بنفس ترتيب مسار التريجر
--      بالظبط — مفيش استثناء ومفيش انعكاس.
--   ٢) L3 دايمًا تصاعدي على id: الرجوع بيقفل الصفوف واحد واحد بـFOR UPDATE على id مرتب، **مش**
--      بـ`where id = any(...) for update` (اللي بيسيب ترتيب القفل لخطة التنفيذ).
--   ٣) L1 قبل L2 في مسار التريجر (الصف الجديد مقفول للمعاملة اللي عملته قبل ما التريجر يشتغل).
--      مسار التمرير على المستأجرين القدام بياخد L2 وبعدها بيدخل صف في fiscal_periods، وده بياخد قفل
--      مفتاح مرجعي (KEY SHARE) على صف الشركة — يعني L1 بعد L2. الحالة دي مش دورة: قفل L2 على مستأجر
--      جديد محدش تاني يقدر يطلبه (الصف لسه مش مرئي)، وقفل L2 على مستأجر قديم محدش تاني بيطلبه أصلًا
--      (المفتاح ده جديد على الملفين ومش مستخدم في أي مسار تاني). اللي ماسك صف شركة بقفل حصري (تعديل
--      أو حذف شركة) ما بينتظرش مفتاحنا، فمفيش دورة؛ أسوأ حالة إن الشركة اتحذفت قبل ما ندخل الصف →
--      خطأ FK → المعاملة كلها ترجع، مفيش كتابة جزئية.
--   ٤) الميجريشن ما بيمسكش قفل على أي صف fiscal_periods قديم: الصفوف اللي بيدخلها جديدة (محدش يقدر
--      ينتظر عليها)، وفحص التغطية قراءة بس. فالمسارات التانية اللي بتقفل فترات مش هتلاقي عندنا قفل صف
--      قديم تستناه.
--   ٥) الرجوع هو المسار الوحيد اللي بيقفل صفوف فترات قديمة، وبياخد L2 (لكل مستأجر، تصاعدي) قبل L3
--      (تصاعدي على id)، وبعدها بيقرأ ويحذف نفس الصفوف المقفولة.
--   ٦) أي مسار جديد (ترحيل قيد، إغلاق/فتح فترة، أي دالة بتقفل فترات) لازم يلتزم بنفس الترتيب. أسوأ
--      أثر لمسار مايلتزمش: deadlock — والقاعدة بتلغي أحد الطرفين، والطرف بتاعنا معاملة واحدة ذرّية
--      بترجع كلها (مفيش تطبيق جزئي) وإعادة التشغيل آمنة.
--   ٧) تنفيذين متوازيين للميجريشن: التاني بيتسجل محاولة تانية وبيخلق صفر (مفيش صف مكرر)، ولو حصل
--      تعارض على رقم المحاولة نفسه بيرفع رسالة واضحة — مفيش كتابة جزئية.
--   ٨) **انتظار القفل محدود:** الملف بيحط `lock_timeout = 5s` جوه المعاملة. أي انتظار أطول بيرفع رسالة
--      واضحة (وقت انتظار قفل) والمعاملة كلها بترجع — مفيش انتظار للأبد ومفيش تطبيق جزئي.
-- **المراجعة ضد مسارات المحاسبة (مقروءة من ملفات المستودع على main، مش من المنشورة):**
--   • public.post_document_atomic — drizzle/migrations/0018_post_document_atomic_post_after_totals.sql
--     ونسخته في supabase/migrations/20261204240000_definer_sweep_pass2.sql: بيقرأ الفترة المفتوحة بـ
--     `select id into v_period_id from public.fiscal_periods …` (قراءة، بلا قفل صف) وبعدها بيدخل في
--     journals. ما بيمسكش قفل صف على الفترات.
--   • public.create_journal_for_delivery_note و public.create_journal_for_goods_receipt —
--     supabase/migrations/20261209170000_accounting_posting_atomic.sql: نفس النمط (قراءة الفترة ثم
--     إدخال قيد)؛ القفل الوحيد في الملف على goods_receipts، مش على الفترات.
--   • public.request_period_reopen(uuid,text) — drizzle/migrations/0009_financial_period_reopen_approval.sql:
--     `select 1 from public.fiscal_periods where id=_period_id … for update` — صف فترة واحد، بـid.
--   • public.resolve_period_reopen(uuid,boolean,text) — نفس الملف: بيقفل صف approval_requests الأول
--     (`for update`)، وبعدها `update public.fiscal_periods … where id=_request.entity_id …` — صف فترة
--     واحد، بـid. ترتيبه: approval_requests ثم fiscal_periods، وهو ما بيمسكش أي حاجة بنمسكها.
--   • مسار التطبيق: fiscalPeriodRepository.closePeriod(id) بيعمل
--     `.from("fiscal_periods").update({is_closed,closed_at,closed_by}).eq("id", id)` عبر PostgREST —
--     صف واحد بـid، وبيعمل update لأعمدة مش من مفاتيح الفهرس. period.service.ts قراءة بس.
--   الخلاصة المقاسة: **مفيش مسار بيقفل أكتر من صف فترة في نفس الوقت**؛ كلها صف واحد بـid، ومفيش مسار
--   بياخد المفتاح الاستشاري بتاعنا. فالترتيب الكلي محفوظ: أقصر مسار بياخد صف واحد، وأطول مسار (الرجوع)
--   بياخدهم تصاعدي على id.
--   تريجر guard_period_reopening بيشتغل على `update of is_closed` بس — الملفين ما بيعملوش update على
--   fiscal_periods (insert في الزرع، delete في الرجوع)، فما بيوقفوش عليه.
-- اللي **ما** اتراجعش: أجسام الدوال على **المنشورة** نفسها (مفيش قراءة على المنشورة في التجميد الحالي)،
-- وإن ملفات المستودع على main هي نفس اللي متطبّق بالظبط — غير متحقق.
--
-- التشغيلات: كل تنفيذ بيتسجل في private.fiscal_period_run بمعرّف تشغيل ورقم محاولة، وقيد فريد على
-- (migration, attempt_no) بيمنع تعارض تنفيذين متوازيين. صفوف الزرع في private.fiscal_period_seed_log
-- مربوطة بمعرّف التشغيل، ومعاها بصمة قيم الصف وقت الزرع. ونتيجة كل مستأجر في التشغيل (عدد الفترات
-- اللي اتعملت له) بتتسجل في private.fiscal_period_run_tenant — عشان الرجوع يقدر يعرف «المتوقع» من
-- سجل، مش من شكل الصفوف.
--
-- ===== قاعدة الفترات المفتوحة: فترة مفتوحة واحدة بس لكل شركة في أي تاريخ =====
-- تراكب فترتين **مفتوحتين** لنفس الشركة **ممنوع نهائيًا** — مش تحذير، رفض.
--   • الفحص المسبق بيفحص كل أزواج الفترات المفتوحة لكل الشركات (تقاطع `daterange(a,b,'[]')`)، ولو فيه
--     زوج متراكب الملف بيقف قبل أي كتابة وبيسمّي **كل** الأزواج: الشركة والفترتين وتواريخهما.
--   • تريجر `trg_fiscal_periods_no_open_overlap` (before insert or update) بيمنع إنشاء أو تعديل فترة
--     مفتوحة بتتراكب مع مفتوحة موجودة لنفس الشركة، ويرفع استثناء بيسمّي الشركة والفترة المتعارضة.
--   • **السباق متغطي:** التريجر بياخد `pg_advisory_xact_lock(hashtext('fiscal_periods:'||tenant_id))`
--     **قبل** الفحص. جلستين متوازيتين بتدخلوا فترتين متراكبتين ما بيشوفوش صف بعض (uncommitted)، والقفل
--     الاستشاري بيسلسلهم لكل شركة: واحدة بتخلص وواحدة بتترفض. من غير أي extension (مفيش btree_gist).
--   • **الفحص بعد القفل locking read** (`for key share` على الصفوف المتعارضة).
--   • **القراءة القافلة لوحدها مش كفاية في REPEATABLE READ:** الـscan بيستخدم snapshot المعاملة، فصف
--     **اتعمل** بعد بداية المعاملة مش هيتلاقى أصلاً (اتقاس: التريجر بعدّى). الحل: **صف حارس** لكل شركة
--     في private.fiscal_period_guard، وبيتعمل عليه **update** (مش `select for update`) **قبل** الفحص:
--     الـupdate بيعمل نسخة صف جديدة، فالمعاملة اللي بدأت قبل صف التاني في REPEATABLE READ بتفشل بـ40001
--     (serialization_failure) بدل ما تكمّل بـsnapshot قديم؛ وفي READ COMMITTED اللي بعده بيشوف الصف
--     الملتزم ويرفض برسالة التراكب. رفض صريح في الحالتين، مش تكرار. (اتقاس على المستويين — V9-5.)
--   • **سقف انتظار القفل جوه التريجر 2 ثانية:** مسار الكتابة العادي (إنشاء شركة/فتح/قفل فترة) ما يعلّقش
--     شاشة المستخدم؛ بعد ثانيتين بيرفع رسالة مفهومة، و`lock_timeout` القديم بيرجع زي ما كان بعد القفل.
--   • **القرار على وجود الصف مش على نص الرسالة:** الرفض بيتقرر من `count(*)` مش من `string_agg`، والرسالة
--     بتحتمل اسم NULL (`coalesce(name,'(بلا اسم) '||id)`) — فصف بلا اسم ما بيسقّطش الرفض.
--   • **من غير أي extension:** الفحص بـ`daterange` المدمج في Postgres، مش `btree_gist` ولا فهرس استبعاد.
--   • الفترات المقفولة ما بتتقاطعش مع القاعدة دي: المقفول مش «مفتوح»، والتغطية بتحسب المفتوح بس.
--
-- ===== البصمة (v3): تمثيل الحقول =====
-- كل حقل بيتحوّل لـ'V<octet_length>:<القيمة>;' أو 'N;' لو الحقل NULL، والنتيجة بتتجمّع وبيتاخد md5،
-- والناتج بيبدأ بـ'v2:'. الصف الغائب ليه ناتج مختلف تمامًا: 'missing'.
--   • بادئة الطول بتمنع التباس الفواصل: 'ab'+'c' مش زي 'a'+'bc'، وفاصلة جوه قيمة مش بتزحزح الحقول.
--     (الترميز القديم كان concat_ws('|', …) وده كان بيسمح بالالتباس ده — اتغيّر في v7.)
--   • **التواريخ والأوقات بتمثيل ثابت مش معتمد على الجلسة:** `to_char(ts at time zone 'UTC',
--     'YYYY-MM-DD"T"HH24:MI:SS.US')` للـtimestamptz و`to_char(date,'YYYY-MM-DD')` للتاريخ. يعني تغيير
--     DateStyle أو TimeZone في جلسة المشغّل **مش بيغيّر البصمة** (الترميز القديم كان بيستخدم ::text وده
--     بيتغيّر مع DateStyle زي 'SQL, DMY'، وtimestamptz::text بيتغيّر مع TimeZone). الترميز ده اتقاس في
--     V8-1: نفس البصمة تحت DateStyle='SQL, DMY' وTimeZone='Asia/Tokyo' وتحت الافتراضي.
--   • NULL ليه ترميزه الخاص (N;): NULL مش زي '' ومش زي false. is_closed = NULL وis_closed = false
--     ليهم بصمتين مختلفتين، وclosed_at = NULL مش زي ''. (الترميز القديم كان بيطوي NULL على '' وfalse.)
--   • «الصف مش موجود» ('missing') مش زي «كل الحقول NULL».
--   • البصمة (v3) بتغطي بقيمها الخام: tenant_id, name, start_date, end_date, is_closed, status,
--     created_at, closed_at, closed_by, updated_at — بتواريخ وأوقات بتمثيل UTC ثابت (فوق).
-- حدودها المعروفة (مقصودة، مش ثغرة):
--   • updated_at جوه البصمة، فهو اللي بيمنع حذف صف **اتلمس**: أي UPDATE على الصف بيغيّر updated_at
--     (التريجر بيحطّها بنفسه)، فبصمة الصف بتختلف والرجوع بيرفض.
--   • يعني الصف اللي اتغيّر واترجّع لنفس القيم **هيتمنع** — وده مقصود: معناه إن حد لمس الصف بعد
--     الزرع، والقرار وقتها لبشري، مش للرجوع.
--   • الحد المتبقي: اللي بيرجّع updated_at نفس القيمة المسجلة بالظبط (أو بيعدّل الصف وهو موقّف
--     التريجر) مش هيبان. ده حد معروف ومكتوب، وما بنتمش ادعاء عكسه.
--   • البصمة بتثبت تطابق القيم الحالية مع اللي اتسجلت وقت الزرع؛ ما بتثبتش إن الصف ما اتغيّرش تاريخيًا.
--
-- سجل التغييرات: v1 → v2 (خمس إصلاحات) → v3 (مراجعة الشريك: تغطية مركبة، is_closed مع status، فهرس
-- فريد، محاولات، حماية الاسم/التواريخ) → v4 (بصمة صف + ملكية + وقفة آمنة بدل إعادة بناء السجل) →
-- v5 (النطاق 2027/2028 بس، قرار الشركات الجديدة موثّق، FOR UPDATE قبل الفحص والحذف، البصمة بتغطي
-- الإغلاق والتحديث، فحص الـFK وتعريف الفهرس وقت التنفيذ، الرجوع بمحاولة مسمّاة، توثيق قفل البناء) →
-- v6 (تعليق بس: تصحيح صياغة النطاق) → v7 (ترتيب أقفال موحّد ومكتوب كقاعدة + قفل تصاعدي على id في
-- الرجوع، بصمة v2 بترميز طول-بادئة وNULL مميّز وصف غائب مميّز، توسيع توثيق أثر الفهرس على الكتابة
-- المباشرة، فحص مسبق بيسمّي كل الشركات اللي عندها فجوة + قسم للمشغّل، سجل نتيجة كل مستأجر في التشغيل
-- عشان نقص صفوف السجل يتسمّى بلا تخمين ملكية، توحيد الوسم بين الملفين، ومراجعة مسارات المحاسبة في
-- المستودع ضد قاعدة الأقفال) → v8 (قاعدة الفترة المفتوحة الواحدة بفحص مسبق وتريجر بلا extension، بصمة
-- v3 بتواريخ UTC ثابتة مش معتمدة على الجلسة، `for key share` على صف الشركة قبل المفتاح الاستشاري في كل
-- مسار، `lock_timeout` برسالة واضحة، حصر كل التبعيات على fiscal_periods مش journals بس، تصحيح وصف
-- توقيت الفحص، ومطابقة عدد الشركات مع قائمة التغطية) → v9 (تسلسل التريجر بصف حارس + قفل استشاري،
-- فحص على العدّ مش على النص، حصر التبعيات وDELETE triggers قبل الحذف، سقف انتظار 2 ثانية في التريجر) →
-- v10 (تحقق الإسناد قبل إسقاط جداول السجل: مفيش إسقاط وفيه فترة بلا إسناد متحقق — التغيير الوحيد).
--
-- ===== إسناد فترات التريجر (زرع بيحصل بعد الترحيل) =====
-- كل زرع من التريجر بيسجّل **صف تشغيل** بنوعه: `private.fiscal_period_run` بـ`kind = 'trigger'` و
-- `attempt_no = NULL`، ومعاه صف في `private.fiscal_period_run_tenant` بعدد الفترات اللي اتعملت. يعني كل
-- فترة عملها التريجر ليها **مالك مسجل** (معرّف تشغيل + شركة + عدد)، مش صف بلا نسبة.
--   • الرجوع ما بيرجّعش محاولات التريجر (نوعها مختلف)، بس **بيسمّيها كلها** بمعرّف التشغيل والشركة والسنة
--     ومعرّف الفترة والتواريخ والحالة والبصمة، قبل إسقاط جداول السجل.
--   • طريقة التعامل معاها لما تلزم (قرار بشري منفصل، مش جزء من الرجوع): شوف هيدر ملف الرجوع، قسم
--     «فترات التريجر».
--
-- ===== تصنيف البنود: مانع مقابل قابل للتأجيل (تسجيل صريح قبل الحكم) =====
-- مانع — عيب في الكود بيفسد بيانات أو بيخلي الرجوع يحذف/يرفض غلط:
--   ٠) حد انتظار القفل (lock_timeout) برسالة واضحة — مانع، مش تحسين تشغيلي.
--   ١) ثبات البصمة عبر إعدادات الجلسة (DateStyle/TimeZone): بصمة متغيّرة = رفض أو قبول غلط للرجوع.
--   ٢) تراكب فترتين مفتوحتين: اختيار فترة غلط في الترحيل = قيد في فترة غلط.
--   ٣) حصر التبعيات قبل الحذف: حذف فترة بيتبعها جدول تاني = صفوف يتيمة أو حذف متسلسل صامت.
--   ٤) ترتيب الأقفال + صف الشركة + الشركات اللي مالهاش صف في سجل التنفيذ: دورة أقفال = تعليق أو فشل.
--   ٥) إسناد فترات التريجر: صف بلا مالك = قرار حذف بالاستنتاج.
-- قابل للتأجيل — وضوح أو تشغيل، مش فساد بيانات (واتصلح قبل كده):
--   • وصف توقيت الفحص المسبق في الهيدر (نص توضيحي).
--   • فرق العدد والقائمة مع اسم الشركة الفاضي (إحصاء/رسالة).
--   • ترتيب حجز صف المحاولة مقابل بناء الفهرس (احتمال فشل تنفيذ متوازي، مفيش كتابة جزئية).
--   • إغلاق المحاولة اللي مالهاش إضافات (حالة سجل — اتصلح).
--   • تفصيل الفترات المتروكة بالشركة والسنة (وضوح لوج — اتصلح).
--   • **lock_timeout مش قابل للتأجيل:** اتصنّف **مانع** (اتنفّذ بـ5 ثواني في الملفين).
--
-- ===== القياسات المسجلة (محليًا، Postgres 16.2، بالـDDL الحقيقي) =====
--   V8-1  البصمة تحت DateStyle='SQL, DMY'/TimeZone='Asia/Tokyo' و'German'/'America/New_York' = نفس البصمة
--         بالحرف (والترميز القديم بـ::text اتغيّر فعلاً: 2027-01-01 → 01/01/2027، و+02 → JST).
--   V8-2  شركتين، كل واحدة بفترة سنوية كاملة + فترة مفتوحة متراكبة → الفحص المسبق سمّى **الزوجين**؛
--         صفر فترات جديدة، صفر فهرس، صفر صف محاولة.
--   V8-3  تريجر التراكب: مفتوحة متراكبة → رفض؛ مقفولة متراكبة → مسموح؛ مفتوحة غير متراكبة → مسموح؛
--         تعديل مقفولة لمفتوحة متراكبة → رفض.
--   V8-4  `lock table … access exclusive` من جلسة تانية → الميجريشن وقف 5 ثواني بالظبط ورفع
--         «could not take the table locks within lock_timeout = 5s … nothing was applied»؛ صفر تطبيق.
--   V8-5  جدول تاني فيه صف بيشاور على فترة من المحاولة → رفض بالاسم والعدد؛ FK بـCASCADE → رفض؛
--         جدول فاضي بـNO ACTION → الرجوع نجح.
--   V8-6  محاولة بصفر إضافات اتقفلت (rolled_back_at) والكائنات اتسقطت بعدها صح.
--   V8-7  زرع تريجر = صف تشغيل kind='trigger' + نتيجة مستأجر؛ والرجوع طبع سطر أثر فيه معرّف التشغيل
--         والشركة والسنة والفترة والتواريخ والبصمة قبل الإسقاط.
--   V8-8  شركة اسمها فاضي: قائمة التغطية طابقت عدد الشركات (4 = 4) وظهرت «(بلا اسم) <id>».
--   V8-9  تعديل شركة متوازي مع الميجريشن: صفر أخطاء (key share ما بيتعارضش مع تعديل عادي).
--   V9-1  جلستين متوازيتين بتحاولوا يدخلوا فترتين مفتوحتين متراكبتين لنفس الشركة → التانية اتسلسلت
--         على القفل، وبعد ما الأولى commitet رفضت بتراكب. صف واحد اتكتب.
--   V9-2  فترة اسمها NULL ومتراكبة → رفض، والرسالة فيها «(بلا اسم)» (القرار على count مش على النص).
--   V9-3  trigger على DELETE على الجدول → الرجوع رفض **قبل** أي حذف وسمّاه.
--   V9-4  الحصر (FKs + views + triggers) بيطلع في اللوج **قبل** الحذف مش بعده.
--   V7-9  تنفيذين متوازيين للميجريشن: صفر deadlock، محاولات 1 و2، 8 فترات.
--   (V9-1 وV9-2 وV9-3 وV9-4 في القايمة فوق)
--   V9-5  REPEATABLE READ: معاملة بدأت قبل صف التاني حاولت تدخل فترة متراكبة → **فشلت** برسالة
--         «a concurrent transaction changed this tenant's periods … nothing was written» (serialization
--         failure من صف الحارس). READ COMMITTED: **رفض** برسالة التراكب. الصفوف الناتجة: 1 في الحالتين.
--   V9-6  جلسة ماسكة القفل الاستشاري + محاولة تعديل فترة → فشلت بعد **2 ثانية** برسالة واضحة،
--         والفترات زي ما هي (مفيش تعليق).
--   V9-6  جلسة ماسكة القفل الاستشاري + محاولة إنشاء شركة → فشلت بعد ~2 ثانية برسالة واضحة، مفيش تعليق.
--   V7-1…V7-13 وV5-1…V5-15 وV8-1…V8-9: أُعيد قياسها كلها على v9 وعدّت.
--
-- متقاس على نسخة محلية (Postgres 16.2) بالـDDL الحقيقي للكائنات اللي الملف بيمسّها:
-- public.tenants، public.fiscal_periods (بأعمدتها وقيودها كما قيست على المنشورة في ١٦ ديسمبر:
-- id, name, start_date, end_date, is_closed, closed_at, closed_by, created_at, updated_at, tenant_id,
-- status default 'open', check valid_period_dates, FK للـtenants, idx_fiscal_periods_tenant_id)،
-- public.journals (fiscal_period_id إجباري)، وتريجر trg_sync_fiscal_period_status.
-- مش منفّذ على المنشورة.

BEGIN;

-- انتظار القفل محدود: أي انتظار أطول من 5 ثواني بيرفع 55P03 والمعاملة كلها ترجع
set local lock_timeout = '5s';

-- L0: أقفال الجدول مرة واحدة، بالترتيب (tenants ثم fiscal_periods)، وبحد زمني ورسالة واضحة.
-- ده بيخلّي الترتيب موحّد من أول لحظة، وبيخلّي أي انتظار قفل يظهر كرسالة مفهومة بدل تعليق.
do $$
begin
  begin
    lock table public.tenants in share row exclusive mode;
    lock table public.fiscal_periods in share row exclusive mode;
  exception
    when lock_not_available then
      raise exception 'fiscal_periods: could not take the table locks within lock_timeout = % (another transaction holds public.tenants or public.fiscal_periods) — nothing was applied; rerun when no long transaction holds them', current_setting('lock_timeout');
  end;
end $$;

-- 0) جداول التشغيلات والسجل ونتيجة كل مستأجر وهدف الرجوع
create table if not exists private.fiscal_period_run (
  run_id                uuid primary key,
  migration             text not null,
  attempt_no            int  not null,
  created_unique_index  boolean not null default false,
  applied_at            timestamptz not null default now(),
  rolled_back_at        timestamptz
);
alter table private.fiscal_period_run add column if not exists attempt_no           int;
alter table private.fiscal_period_run add column if not exists created_unique_index boolean not null default false;
alter table private.fiscal_period_run add column if not exists rolled_back_at       timestamptz;
alter table private.fiscal_period_run add column if not exists periods_created     int not null default 0;
alter table private.fiscal_period_run add column if not exists tenants_scanned     int not null default 0;
alter table private.fiscal_period_run add column if not exists kind                text not null default 'migration';
-- صفوف التريجر مالهاش رقم محاولة (attempt_no = NULL): الرقم معناه «محاولة ميجريشن»
alter table private.fiscal_period_run alter column attempt_no drop not null;
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'fiscal_period_run_kind_chk'
                    and conrelid = 'private.fiscal_period_run'::regclass) then
    alter table private.fiscal_period_run
      add constraint fiscal_period_run_kind_chk check (kind in ('migration', 'trigger'));
  end if;
end $$;
do $$
begin
  if exists (select 1 from pg_constraint
              where conname = 'fiscal_period_run_pkey'
                and conrelid = 'private.fiscal_period_run'::regclass) then
    if exists (select 1 from pg_constraint c
                join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
               where c.conname = 'fiscal_period_run_pkey'
                 and c.conrelid = 'private.fiscal_period_run'::regclass
                 and a.attname = 'migration') then
      execute 'alter table private.fiscal_period_run drop constraint fiscal_period_run_pkey';
      execute 'alter table private.fiscal_period_run add primary key (run_id)';
    end if;
  end if;
end $$;
create unique index if not exists ux_fiscal_period_run_attempt
  on private.fiscal_period_run (migration, attempt_no);
revoke all on private.fiscal_period_run from public, anon, authenticated, service_role;

create table if not exists private.fiscal_period_seed_log (
  id         bigserial primary key,
  migration  text not null,
  run_id     uuid,
  tenant_id  uuid not null,
  period_id  uuid not null,
  year       int,
  start_date date,
  end_date   date,
  row_fingerprint   text,
  period_created_at timestamptz,
  created_at timestamptz not null default now()
);
alter table private.fiscal_period_seed_log add column if not exists run_id     uuid;
alter table private.fiscal_period_seed_log add column if not exists year       int;
alter table private.fiscal_period_seed_log add column if not exists start_date date;
alter table private.fiscal_period_seed_log add column if not exists end_date   date;
alter table private.fiscal_period_seed_log add column if not exists row_fingerprint   text;
alter table private.fiscal_period_seed_log add column if not exists period_created_at timestamptz;
revoke all on private.fiscal_period_seed_log from public, anon, authenticated, service_role;
revoke all on sequence private.fiscal_period_seed_log_id_seq from public, anon, authenticated, service_role;

-- نتيجة كل مستأجر في التشغيل: ده اللي بيخلّي «المتوقع» في الرجوع معروف من سجل، مش مستنتج من شكل الصفوف
create table if not exists private.fiscal_period_run_tenant (
  run_id          uuid not null,
  tenant_id       uuid not null,
  slug            text,
  periods_created int  not null,
  primary key (run_id, tenant_id)
);
revoke all on private.fiscal_period_run_tenant from public, anon, authenticated, service_role;

-- صف حارس لكل شركة: قفل صف موجود مسبقًا، بيتعارض مهما كان مستوى العزل (مش زي القراءة العادية)
create table if not exists private.fiscal_period_guard (
  tenant_id uuid primary key
);
revoke all on private.fiscal_period_guard from public, anon, authenticated, service_role;

-- جدول صغير بيملأه المشغّل قبل ملف الرجوع: بيسمّي المحاولة المطلوب الرجوع عنها
create table if not exists private.fiscal_rollback_target (
  run_id       uuid primary key,
  requested_at timestamptz not null default now()
);
revoke all on private.fiscal_rollback_target from public, anon, authenticated, service_role;

-- 1أ) ترميز حقل واحد للبصمة: طول-بادئة، وNULL ليه ترميزه
create or replace function private.fiscal_fp_field(_v text)
returns text
language sql
immutable
set search_path = pg_catalog, pg_temp
as $fn$
  select case when _v is null then 'N;'
              else 'V' || octet_length(_v)::text || ':' || _v || ';' end
$fn$;
revoke all on function private.fiscal_fp_field(text) from public, anon, authenticated, service_role;

-- 1أ-٢) تمثيل ثابت للتواريخ والأوقات (UTC)، مش معتمد على DateStyle/TimeZone في الجلسة
create or replace function private.fiscal_fp_ts(_t timestamptz)
returns text
language sql
stable
set search_path = pg_catalog, pg_temp
as $fn$
  select case when _t is null then null
              else to_char(_t at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US') end
$fn$;
revoke all on function private.fiscal_fp_ts(timestamptz) from public, anon, authenticated, service_role;

create or replace function private.fiscal_fp_date(_d date)
returns text
language sql
stable
set search_path = pg_catalog, pg_temp
as $fn$
  select case when _d is null then null else to_char(_d, 'YYYY-MM-DD') end
$fn$;
revoke all on function private.fiscal_fp_date(date) from public, anon, authenticated, service_role;

-- 1ب) بصمة قيم الصف الحالية (تنفيذ واحد يستخدمه الزرع والرجوع، عشان مفيش تنفيذين يختلفوا)
create or replace function private.fiscal_period_fp(_period_id uuid)
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  _p public.fiscal_periods;
begin
  select * into _p from public.fiscal_periods where id = _period_id;
  if not found then
    return 'missing';
  end if;
  return 'v3:' || md5(
           private.fiscal_fp_field(_p.tenant_id::text) ||
           private.fiscal_fp_field(_p.name) ||
           private.fiscal_fp_field(private.fiscal_fp_date(_p.start_date)) ||
           private.fiscal_fp_field(private.fiscal_fp_date(_p.end_date)) ||
           private.fiscal_fp_field(_p.is_closed::text) ||
           private.fiscal_fp_field(_p.status) ||
           private.fiscal_fp_field(private.fiscal_fp_ts(_p.created_at)) ||
           private.fiscal_fp_field(private.fiscal_fp_ts(_p.closed_at)) ||
           private.fiscal_fp_field(_p.closed_by::text) ||
           private.fiscal_fp_field(private.fiscal_fp_ts(_p.updated_at)));
end
$fn$;
revoke all on function private.fiscal_period_fp(uuid) from public, anon, authenticated, service_role;

-- 2) أول يوم مش مغطى في المدى (NULL = مغطى بالكامل)
create or replace function private.fiscal_periods_gap(_tenant_id uuid, _start date, _end date)
returns date
language plpgsql
stable
set search_path = public, pg_temp
as $fn$
declare
  _cursor date := _start;
  r record;
begin
  if _tenant_id is null then
    return _start;
  end if;

  for r in select fp.start_date, fp.end_date
             from public.fiscal_periods fp
            where fp.tenant_id  = _tenant_id
              and fp.status     = 'open'
              and coalesce(fp.is_closed, false) = false
              and fp.end_date   >= _start
              and fp.start_date <= _end
            order by fp.start_date, fp.end_date
  loop
    exit when _cursor > _end;
    if r.start_date > _cursor then
      exit;
    end if;
    if r.end_date >= _cursor then
      _cursor := r.end_date + 1;
    end if;
  end loop;

  if _cursor > _end then
    return null;
  end if;
  return _cursor;
end
$fn$;
revoke all on function private.fiscal_periods_gap(uuid, date, date) from public, anon, authenticated, service_role;

-- 3) ضمان فترات 2027 و2028 لمستأجر واحد
create or replace function private.ensure_fiscal_periods(_tenant_id uuid, _run_id uuid)
returns int
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _years    int[] := array[2027, 2028];
  _y        int;
  _start    date;
  _end      date;
  _gap      date;
  _period   uuid;
  _pca      timestamptz;
  _fp       text;
  _slug     text;
  _existing text;
  _created  int := 0;
begin
  if _tenant_id is null then
    return 0;
  end if;

  -- L1: صف الشركة (key share) قبل أي قفل تاني — نفس ترتيب مسار التريجر
  perform 1 from public.tenants t where t.id = _tenant_id for key share;

  -- L1.5: صف الحارس (قفل صف موجود مسبقًا) — بيتعارض مهما كان مستوى العزل
  insert into private.fiscal_period_guard(tenant_id) values (_tenant_id)
    on conflict (tenant_id) do nothing;
  update private.fiscal_period_guard set tenant_id = tenant_id where tenant_id = _tenant_id;

  -- L2: قفل استشاري لكل مستأجر (الترتيب الكلي في الهيدر)
  perform pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tenant_id::text));

  select t.slug into _slug from public.tenants t where t.id = _tenant_id;

  foreach _y in array _years loop
    _start := make_date(_y, 1, 1);
    _end   := make_date(_y, 12, 31);

    _gap := private.fiscal_periods_gap(_tenant_id, _start, _end);
    if _gap is null then
      continue;
    end if;

    select string_agg(fp.name || ' (' || fp.start_date::text || ' .. ' || fp.end_date::text || ') ['
                      || fp.status || case when coalesce(fp.is_closed, false) then ', is_closed' else '' end || ']', ', ')
      into _existing
      from public.fiscal_periods fp
     where fp.tenant_id  = _tenant_id
       and fp.end_date   >= _start
       and fp.start_date <= _end;

    if _existing is not null then
      raise exception 'fiscal_periods %: tenant % is not fully covered by open periods — first uncovered date %, year ends %; existing periods: % — migration stopped, nothing created; a human decides (reopen, extend or split) and the migration is rerun',
        _y, coalesce(_slug, _tenant_id::text), _gap, _end, _existing;
    end if;

    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tenant_id, 'السنة المالية ' || _y::text, _start, _end, false)
    returning id, created_at into _period, _pca;

    _fp := private.fiscal_period_fp(_period);

    insert into private.fiscal_period_seed_log
      (migration, run_id, tenant_id, period_id, year, start_date, end_date, row_fingerprint, period_created_at)
    values ('20261216120000_fiscal_periods_ensure_current_2027_2028', _run_id, _tenant_id, _period, _y, _start, _end, _fp, _pca);

    _created := _created + 1;
  end loop;

  return _created;
end
$fn$;
revoke all on function private.ensure_fiscal_periods(uuid, uuid) from public, anon, authenticated, service_role;

-- 4) فحص الـFK، تكرار الحدود، فحص مسبق لكل الشركات، الفهرس، تسجيل محاولة، وتمرير على المستأجرين
do $$
declare
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid := gen_random_uuid();
  _attempt    int;
  _years      int[] := array[2027, 2028];
  _dups       text;
  _fk_name    text;
  _fk_del     "char";
  _idx_exists boolean := false;
  _idx_ok     boolean := false;
  _idxdef     text;
  _blocked_n  int;
  _blocked    text;
  _ov_n       int;
  _ov         text;
  _dep_n      int;
  _deps       text;
  _views_n    int;
  _views      text;
  _trg_n      int;
  _trg        text;
  r           record;
  _n          int;
  _total      int := 0;
  _scanned    int := 0;
  _logged     int;
  _recorded   int;
begin
  begin
  -- 4أ) الـFK اللي الرجوع بيعتمد عليه: موجود وبيمنع الحذف (NO ACTION / RESTRICT)
  select c.conname, c.confdeltype
    into _fk_name, _fk_del
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
   where c.contype = 'f'
     and c.conrelid  = 'public.journals'::regclass
     and c.confrelid = 'public.fiscal_periods'::regclass
     and a.attname   = 'fiscal_period_id';
  if _fk_name is null then
    raise exception 'fiscal_periods: expected FK public.journals(fiscal_period_id) -> public.fiscal_periods was not found — migration stopped, nothing created';
  end if;
  if _fk_del not in ('a', 'r') then
    raise exception 'fiscal_periods: FK % has on-delete = % (expected NO ACTION/RESTRICT) — migration stopped, nothing created; deleting a period with journals must be refused by the database',
      _fk_name, _fk_del;
  end if;
  raise notice 'fiscal_periods: FK check ok — % (on delete %)', _fk_name, _fk_del;

  -- 4ب) تكرار مطابق الحدود (نفس البداية والنهاية لنفس المستأجر)
  select string_agg(x.tenant_id::text || ' ' || x.start_date::text || ' .. ' || x.end_date::text || ' ×' || x.n::text, ', ')
    into _dups
    from (select tenant_id, start_date, end_date, count(*) as n
            from public.fiscal_periods
           where tenant_id is not null
           group by tenant_id, start_date, end_date
          having count(*) > 1) x;
  if _dups is not null then
    raise exception 'fiscal_periods: duplicate periods with identical boundaries already exist (%), so the unique guard cannot be created — migration stopped, nothing created; a human decides which row to keep', _dups;
  end if;

  -- 4ج) فحص مسبق: كل شركة/سنة عندها فجوة **وفي نفس الوقت** فترات موجودة في السنة → الرسالة بتسمّي الكل
  select count(*), string_agg(x.line, E'\n  - ' order by x.slug, x.y)
    into _blocked_n, _blocked
    from (select t.slug,
                 u.y,
                 t.slug || ' / ' || u.y::text
                 || ': أول تاريخ مش مغطى ' || g.gap::text
                 || '، السنة بتنتهي ' || make_date(u.y, 12, 31)::text
                 || '؛ الفترات الموجودة في السنة: ' || e.existing as line
            from public.tenants t
            cross join unnest(_years) as u(y)
            cross join lateral (select private.fiscal_periods_gap(t.id, make_date(u.y, 1, 1), make_date(u.y, 12, 31)) as gap) g
            cross join lateral (
              select string_agg(coalesce(fp.name, '(بلا اسم) ' || fp.id::text) || ' (' || fp.start_date::text || ' .. ' || fp.end_date::text || ') ['
                                || fp.status || case when coalesce(fp.is_closed, false) then ', is_closed' else '' end || ']', ', ')
                from public.fiscal_periods fp
               where fp.tenant_id  = t.id
                 and fp.end_date   >= make_date(u.y, 1, 1)
                 and fp.start_date <= make_date(u.y, 12, 31)
            ) e(existing)
           where g.gap is not null
             and e.existing is not null) x;
  if coalesce(_blocked_n, 0) > 0 then
    raise exception E'fiscal_periods: the run stopped before creating anything — % tenant/year(s) are not fully covered by open periods and already have periods in that year:\n  - %\nNothing was created (no period, no index, no attempt row). A human decides per tenant — reopen, extend or split — then the migration is rerun; see the operator section in the header of this file.',
      _blocked_n, _blocked;
  end if;
  raise notice 'fiscal_periods: pre-flight scan ok — no tenant/year is blocked by existing periods';

  -- 4ج-٢) تراكب بين فترتين **مفتوحتين** لنفس الشركة → ممنوع نهائيًا، والرسالة بتسمّي كل الأزواج
  select count(*), string_agg(z.line, E'\n  - ' order by z.slug, z.a_start)
    into _ov_n, _ov
    from (select coalesce(t.slug, a.tenant_id::text) as slug,
                 a.start_date as a_start,
                 coalesce(t.slug, a.tenant_id::text) || ': «' || coalesce(a.name, '(بلا اسم) ' || a.id::text) || '» ('
                 || a.start_date::text || ' .. ' || a.end_date::text || ')'
                 || ' مع «' || coalesce(b.name, '(بلا اسم) ' || b.id::text) || '» ('
                 || b.start_date::text || ' .. ' || b.end_date::text || ')' as line
            from public.fiscal_periods a
            join public.fiscal_periods b
              on b.tenant_id = a.tenant_id
             and b.id > a.id
             and daterange(b.start_date, b.end_date, '[]') && daterange(a.start_date, a.end_date, '[]')
            left join public.tenants t on t.id = a.tenant_id
           where a.tenant_id is not null
             and a.status = 'open' and coalesce(a.is_closed, false) = false
             and b.status = 'open' and coalesce(b.is_closed, false) = false) z;
  if coalesce(_ov_n, 0) > 0 then
    raise exception E'fiscal_periods: the run stopped before creating anything — % pair(s) of OPEN periods overlap for the same tenant, and one open period per date per tenant is the rule:\n  - %\nNothing was created. A human decides which period to keep, close or split, then the migration is rerun; see the operator section in the header of this file.',
      _ov_n, _ov;
  end if;
  raise notice 'fiscal_periods: overlap scan ok — no two open periods of the same tenant overlap';

  -- 4ج-٣) حصر التبعيات على public.fiscal_periods (كل الـFKs من أي جدول + الـviews + الـtriggers)
  select count(*), string_agg(z.d, ', ' order by z.d)
    into _dep_n, _deps
    from (select c.conrelid::regclass::text || '(' || a.attname || ') on delete ' || c.confdeltype::text as d
            from pg_constraint c
            join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
           where c.contype = 'f' and c.confrelid = 'public.fiscal_periods'::regclass) z;

  select count(*), string_agg(distinct v.relname, ', ')
    into _views_n, _views
    from pg_depend d
    join pg_rewrite rw on rw.oid = d.objid
    join pg_class v on v.oid = rw.ev_class
   where d.refobjid = 'public.fiscal_periods'::regclass
     and v.relkind in ('v', 'm')
     and v.oid <> 'public.fiscal_periods'::regclass;

  select count(*), string_agg(tgname, ', ')
    into _trg_n, _trg
    from pg_trigger
   where tgrelid = 'public.fiscal_periods'::regclass and not tgisinternal;

  raise notice 'fiscal_periods: dependency inventory — % foreign key(s) [%]; % view(s) [%]; % trigger(s) [%]',
    coalesce(_dep_n, 0), coalesce(_deps, '-'), coalesce(_views_n, 0), coalesce(_views, '-'), coalesce(_trg_n, 0), coalesce(_trg, '-');

  -- 4د) فهرس فريد: فحص التعريف (مش الاسم)، وبعدها بناء لو مش موجود
  select true into _idx_exists
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'ux_fiscal_periods_tenant_span' and c.relkind = 'i';
  if coalesce(_idx_exists, false) then
    select (i.indisunique
            and i.indnkeyatts = 3
            and pg_get_indexdef(i.indexrelid) like '%(tenant_id, start_date, end_date)%'
            and pg_get_expr(i.indpred, i.indrelid) = '(tenant_id IS NOT NULL)')
      into _idx_ok
      from pg_index i
      join pg_class c on c.oid = i.indexrelid
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relname = 'ux_fiscal_periods_tenant_span';
    if not coalesce(_idx_ok, false) then
      raise exception 'fiscal_periods: an index named ux_fiscal_periods_tenant_span exists but its definition is not the expected unique (tenant_id, start_date, end_date) where tenant_id is not null — migration stopped, nothing created; a human decides';
    end if;
  else
    execute 'create unique index if not exists ux_fiscal_periods_tenant_span on public.fiscal_periods (tenant_id, start_date, end_date) where tenant_id is not null';
  end if;
  select indexdef into _idxdef from pg_indexes
   where schemaname = 'public' and indexname = 'ux_fiscal_periods_tenant_span';
  if _idxdef is null or _idxdef not like '%UNIQUE%' then
    raise exception 'fiscal_periods: unique guard is missing after creation attempt — migration stopped, nothing created';
  end if;
  raise notice 'fiscal_periods: unique guard ok — %', _idxdef;

  -- 4د-٢) صف حارس لكل شركة موجودة: عشان كل كتابة على الفترات تلاقي صف موجود مسبقًا تقفله
  insert into private.fiscal_period_guard (tenant_id)
  select t.id from public.tenants t
  on conflict (tenant_id) do nothing;

  -- 4هـ) محاولة جديدة
  select coalesce(max(attempt_no), 0) + 1 into _attempt
    from private.fiscal_period_run where migration = _label;
  insert into private.fiscal_period_run (run_id, migration, attempt_no, created_unique_index)
  values (_run, _label, _attempt, not coalesce(_idx_exists, false))
  on conflict (migration, attempt_no) do nothing;
  if not found then
    raise exception 'fiscal_periods: another run of this migration is already recording attempt % — nothing created; rerun after it finishes', _attempt;
  end if;

  -- 4و) تمرير على المستأجرين بترتيب tenant_id تصاعدي (قاعدة الأقفال)، ونتيجة كل مستأجر بتتسجل
  for r in select id, slug from public.tenants order by id loop
    _n := private.ensure_fiscal_periods(r.id, _run);
    insert into private.fiscal_period_run_tenant (run_id, tenant_id, slug, periods_created)
    values (_run, r.id, r.slug, _n);
    _total   := _total + _n;
    _scanned := _scanned + 1;
    raise notice 'fiscal_periods: attempt % tenant % -> % period(s) created', _attempt, r.slug, _n;
  end loop;

  -- 4ز) فحص داخلي: صفوف السجل لازم تساوي مجموع اللي اتسجل لكل مستأجر، وإلا المعاملة كلها ترجع
  select count(*) into _logged from private.fiscal_period_seed_log where migration = _label and run_id = _run;
  select coalesce(sum(periods_created), 0) into _recorded
    from private.fiscal_period_run_tenant where run_id = _run;
  if _logged <> _recorded then
    raise exception 'fiscal_periods: internal check failed — % seed-log row(s) for attempt % but % period(s) recorded per tenant — whole transaction rolled back',
      _logged, _attempt, _recorded;
  end if;

  update private.fiscal_period_run
     set periods_created = _total,
         tenants_scanned = _scanned
   where run_id = _run;

  raise notice 'fiscal_periods: attempt % created % period(s) across % tenant(s)', _attempt, _total, _scanned;
  exception
    when lock_not_available then
      raise exception 'fiscal_periods: timed out waiting for a lock (lock_timeout = %) on public.fiscal_periods, public.tenants or the log tables — nothing was applied, the whole transaction rolled back. Rerun when no long transaction holds those tables.', current_setting('lock_timeout');
  end;
end $$;

-- 5) نفس الضمان لأي مستأجر جديد — بلا exception handler: فشل الزرع = فشل إنشاء الشركة (قرار)
create or replace function private.tenants_seed_fiscal_periods()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _run uuid := gen_random_uuid();
  _n   int;
begin
  -- إسناد صريح: كل زرع من التريجر ليه صف تشغيل بنوعه (kind = 'trigger') ونتيجته لكل مستأجر
  insert into private.fiscal_period_run (run_id, migration, attempt_no, kind, created_unique_index)
  values (_run, '20261216120000_fiscal_periods_ensure_current_2027_2028', null, 'trigger', false);

  _n := private.ensure_fiscal_periods(NEW.id, _run);

  insert into private.fiscal_period_run_tenant (run_id, tenant_id, slug, periods_created)
  values (_run, NEW.id, NEW.slug, _n);

  update private.fiscal_period_run
     set periods_created = _n, tenants_scanned = 1
   where run_id = _run;

  return NEW;
end
$fn$;
revoke all on function private.tenants_seed_fiscal_periods() from public, anon, authenticated, service_role;

drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
create trigger trg_tenants_seed_fiscal_periods
  after insert on public.tenants
  for each row execute function private.tenants_seed_fiscal_periods();

-- 5ب) منع تراكب فترتين مفتوحتين لنفس الشركة (في الكود، بلا extension)
create or replace function private.fiscal_periods_no_open_overlap()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  _n        int;
  _other    text;
  _old_lock text;
  _r        record;
begin
  if new.tenant_id is null then
    return new;
  end if;
  -- «مفتوحة» بتتحدد من is_closed: التريجر trg_sync_fiscal_period_status بيشتق status منها، ولو اعتمدنا
  -- على new.status هنا كان تعديل مقفولة لمفتوحة (is_closed=false) هيتخطى الفحص قبل ما الـsync يشتغل.
  if coalesce(new.is_closed, false) then
    return new;
  end if;

  -- تسلسل لكل شركة **قبل** الفحص: جلستين متوازيتين بتدخلوا فترتين متراكبتين ما بيشوفوش صف بعض
  -- (الصفوف لسه uncommitted)، فالقفل الاستشاري هو اللي بيمنع السباق. نفس المفتاح المستخدم في الملفين،
  -- ومفيش أي extension.
  -- سقف انتظار القفل **جوه التريجر**: مسار الكتابة العادي ما ينفعش يعلّق شاشة المستخدم. بنحفظ القيمة
  -- القديمة وبنرجّعها بعد القفل عشان ما نغيّرش سلوك باقي المعاملة.
  _old_lock := current_setting('lock_timeout');
  perform set_config('lock_timeout', '2s', true);
  begin
    -- L1.5: صف الحارس — قفل صف **موجود مسبقًا**، فبيتعارض مهما كان مستوى العزل: في READ COMMITTED
    -- الفحص اللي بعده بيشوف الصف الملتزم، وفي REPEATABLE READ المعاملة بتفشل بـ40001 بدل ما تكرر
    -- (القراءة العادية في RR بتشوف snapshot قديم ومش هتشوف صف اتكتب بعد بداية المعاملة).
    insert into private.fiscal_period_guard (tenant_id) values (new.tenant_id)
      on conflict (tenant_id) do nothing;
    -- update مش select for update: الـupdate بيعمل نسخة صف جديدة، فمعاملة REPEATABLE READ بدأت قبل
    -- صف التاني بتفشل بـ40001 (serialization_failure) بدل ما تكمّل بـsnapshot قديم. القفل لوحده ما
    -- بيكفي لأنه ما بيغيّرش نسخة الصف.
    update private.fiscal_period_guard set tenant_id = tenant_id where tenant_id = new.tenant_id;

    -- L2: القفل الاستشاري (نفس مفتاح الملفين) — تسلسل إضافي لنفس الشركة
    perform pg_advisory_xact_lock(hashtext('fiscal_periods:' || new.tenant_id::text));
  exception
    when lock_not_available then
      perform set_config('lock_timeout', _old_lock, true);
      raise exception 'fiscal_periods: another transaction is creating, closing or reopening a period for this tenant (waited up to 2s) — nothing was written; retry in a moment';
    when serialization_failure then
      perform set_config('lock_timeout', _old_lock, true);
      raise exception 'fiscal_periods: a concurrent transaction changed this tenant''s periods while this statement was running — nothing was written; retry the operation';
  end;
  perform set_config('lock_timeout', _old_lock, true);

  -- الفحص بعد القفل لازم يكون **locking read**: القراءة القافلة بتشوف آخر نسخة ملتزمة مهما كان مستوى
  -- العزل، فحتى REPEATABLE READ ما بيشوفش snapshot قديم ويتخطى الصف اللي اتكتب واتلتزم.
  -- والقرار على **وجود صف** مش على نص الرسالة: اسم NULL ما بيسقّطش الرفض.
  _n := 0;
  for _r in select o.id, o.name, o.start_date, o.end_date
              from public.fiscal_periods o
             where o.tenant_id = new.tenant_id
               and o.id is distinct from new.id
               and o.status = 'open'
               and coalesce(o.is_closed, false) = false
               and daterange(o.start_date, o.end_date, '[]') && daterange(new.start_date, new.end_date, '[]')
               for key share
  loop
    _n := _n + 1;
    _other := coalesce(_other || ', ', '')
              || coalesce(_r.name, '(بلا اسم) ' || _r.id::text)
              || ' (' || _r.start_date::text || ' .. ' || _r.end_date::text || ')';
  end loop;

  if _n > 0 then
    raise exception 'fiscal_periods: an OPEN period (% .. %) for tenant % would overlap open period(s) % — one open period per date per tenant; nothing was written (close, split or reopen instead)',
      new.start_date, new.end_date, coalesce(new.tenant_id::text, '?'), coalesce(_other, '(بلا اسم)');
  end if;
  return new;
end
$fn$;
revoke all on function private.fiscal_periods_no_open_overlap() from public, anon, authenticated, service_role;

drop trigger if exists trg_fiscal_periods_no_open_overlap on public.fiscal_periods;
create trigger trg_fiscal_periods_no_open_overlap
  before insert or update on public.fiscal_periods
  for each row execute function private.fiscal_periods_no_open_overlap();

-- 6) الضمان النهائي: أي (مستأجر، سنة) من 2027/2028 فيها فجوة → استثناء بالتاريخ
do $$
declare
  _years int[] := array[2027, 2028];
  _bad   text;
  _nulls int;
  _names text;
  _cover text;
  _tenants int;
  _listed int;
begin
  select string_agg(t.slug || ' / ' || u.y::text || ' (فجوة من ' || g.gap::text || ')', ', ')
    into _bad
    from public.tenants t
    cross join unnest(_years) as u(y)
    cross join lateral (select private.fiscal_periods_gap(t.id, make_date(u.y, 1, 1), make_date(u.y, 12, 31)) as gap) g
   where g.gap is not null;

  if _bad is not null then
    raise exception 'fiscal_periods: guarantee failed — % (nothing committed)', _bad;
  end if;

  select count(*), string_agg(name || ' (' || start_date::text || ' .. ' || end_date::text || ')', ', ')
    into _nulls, _names
    from public.fiscal_periods
   where tenant_id is null;
  if _nulls > 0 then
    raise notice 'fiscal_periods: % legacy row(s) with tenant_id = NULL (%): these are NOT coverage for any tenant and were left as is',
      _nulls, _names;
  end if;

  select string_agg(s.label || ': ' || s.periods || ' period(s) (' || s.open_periods || ' open)', ' | ' order by s.label)
    into _cover
    from (select coalesce(nullif(t2.slug, ''), '(بلا اسم) ' || t2.id::text) as label,
                 count(fp.id) as periods,
                 count(fp.id) filter (where fp.status = 'open' and coalesce(fp.is_closed, false) = false) as open_periods
            from public.tenants t2
            left join public.fiscal_periods fp on fp.tenant_id = t2.id
           group by t2.id, t2.slug) s;

  -- مطابقة عدد الشركات مع قائمة التغطية: كل مستأجر بيظهر مرة واحدة حتى لو الاسم فاضي
  select count(*) into _tenants from public.tenants;
  select count(*) into _listed
    from (select t3.id
            from public.tenants t3
            left join public.fiscal_periods fp3 on fp3.tenant_id = t3.id
           group by t3.id) q;
  if _listed <> _tenants then
    raise exception 'fiscal_periods: coverage list has % tenant(s) but public.tenants has % — nothing committed', _listed, _tenants;
  end if;

  raise notice 'fiscal_periods: every tenant is fully covered by open periods for 2027 and 2028 (% tenants) — coverage: %', _tenants, _cover;
end $$;

COMMIT;
