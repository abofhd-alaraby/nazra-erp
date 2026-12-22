-- 20261216120000_fiscal_periods_ensure_current_2027_2028.sql | v7 | sha256 of lines 2..N = 33369e91d483e6f581f4e295dee96fa16f366a096e2bdd2ce99d9aa6397f8f88 | pair: 20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql v7 | sha256 of lines 2..N = 91351af48da4a92e6d0ba3721a819b87c12186bd44d4a0ef46800afcf0c9e69e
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
--   L1  صف public.tenants: صاحب المعاملة اللي بيعمل insert للشركة بيمسك الصف الجديد قبل التريجر.
--   L2  قفل استشاري واحد لكل مستأجر: pg_advisory_xact_lock(hashtext('fiscal_periods:' || tenant_id)).
--   L3  صفوف public.fiscal_periods: تُقفل **بترتيب تصاعدي على id، صف واحد في المرة**.
--   L4  صفوف public.journals: ترتيب تصاعدي على id. الملفين ما بيقفلوش صفوف journals أصلًا (عدّ قراءة بس).
-- القواعد:
--   ١) ممنوع تمسك L2 أو L3 لمستأجر وتطلب L2 أو L3 لمستأجر تاني. الملف بيمشي على المستأجرين واحد
--      واحد بترتيب tenant_id تصاعدي، فالرجوع والزرع بياخدوا نفس الترتيب لو اشتغلوا في نفس الوقت.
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
--   ٧) تنفيذين متوازيين للميجريشن: التاني بيقف برسالة واضحة (رقم المحاولة محجوز) بدل ما يتعارك على
--      صف المحاولة — مفيش كتابة جزئية.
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
-- ===== البصمة (v2): تمثيل الحقول =====
-- كل حقل بيتحوّل لـ'V<octet_length>:<القيمة>;' أو 'N;' لو الحقل NULL، والنتيجة بتتجمّع وبيتاخد md5،
-- والناتج بيبدأ بـ'v2:'. الصف الغائب ليه ناتج مختلف تمامًا: 'missing'.
--   • بادئة الطول بتمنع التباس الفواصل: 'ab'+'c' مش زي 'a'+'bc'، وفاصلة جوه قيمة مش بتزحزح الحقول.
--     (الترميز القديم كان concat_ws('|', …) وده كان بيسمح بالالتباس ده — اتغيّر في v7.)
--   • NULL ليه ترميزه الخاص (N;): NULL مش زي '' ومش زي false. is_closed = NULL وis_closed = false
--     ليهم بصمتين مختلفتين، وclosed_at = NULL مش زي ''. (الترميز القديم كان بيطوي NULL على '' وfalse.)
--   • «الصف مش موجود» ('missing') مش زي «كل الحقول NULL».
--   • البصمة بتغطي بقيمها الخام: tenant_id, name, start_date, end_date, is_closed, status,
--     created_at, closed_at, closed_by, updated_at.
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
-- المستودع ضد قاعدة الأقفال).
--
-- متقاس على نسخة محلية (Postgres 16.2) بالـDDL الحقيقي للكائنات اللي الملف بيمسّها:
-- public.tenants، public.fiscal_periods (بأعمدتها وقيودها كما قيست على المنشورة في ١٦ ديسمبر:
-- id, name, start_date, end_date, is_closed, closed_at, closed_by, created_at, updated_at, tenant_id,
-- status default 'open', check valid_period_dates, FK للـtenants, idx_fiscal_periods_tenant_id)،
-- public.journals (fiscal_period_id إجباري)، وتريجر trg_sync_fiscal_period_status.
-- مش منفّذ على المنشورة.

BEGIN;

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
  return 'v2:' || md5(
           private.fiscal_fp_field(_p.tenant_id::text) ||
           private.fiscal_fp_field(_p.name) ||
           private.fiscal_fp_field(_p.start_date::text) ||
           private.fiscal_fp_field(_p.end_date::text) ||
           private.fiscal_fp_field(_p.is_closed::text) ||
           private.fiscal_fp_field(_p.status) ||
           private.fiscal_fp_field(_p.created_at::text) ||
           private.fiscal_fp_field(_p.closed_at::text) ||
           private.fiscal_fp_field(_p.closed_by::text) ||
           private.fiscal_fp_field(_p.updated_at::text));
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
  r           record;
  _n          int;
  _total      int := 0;
  _scanned    int := 0;
  _logged     int;
  _recorded   int;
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
              select string_agg(fp.name || ' (' || fp.start_date::text || ' .. ' || fp.end_date::text || ') ['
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
end $$;

-- 5) نفس الضمان لأي مستأجر جديد — بلا exception handler: فشل الزرع = فشل إنشاء الشركة (قرار)
create or replace function private.tenants_seed_fiscal_periods()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
begin
  perform private.ensure_fiscal_periods(NEW.id, gen_random_uuid());
  return NEW;
end
$fn$;
revoke all on function private.tenants_seed_fiscal_periods() from public, anon, authenticated, service_role;

drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
create trigger trg_tenants_seed_fiscal_periods
  after insert on public.tenants
  for each row execute function private.tenants_seed_fiscal_periods();

-- 6) الضمان النهائي: أي (مستأجر، سنة) من 2027/2028 فيها فجوة → استثناء بالتاريخ
do $$
declare
  _years int[] := array[2027, 2028];
  _bad   text;
  _nulls int;
  _names text;
  _cover text;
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

  select string_agg(s.slug || ': ' || s.periods || ' period(s) (' || s.open_periods || ' open)', ' | ' order by s.slug)
    into _cover
    from (select t2.slug,
                 count(fp.id) as periods,
                 count(fp.id) filter (where fp.status = 'open' and coalesce(fp.is_closed, false) = false) as open_periods
            from public.tenants t2
            left join public.fiscal_periods fp on fp.tenant_id = t2.id
           group by t2.slug) s;

  raise notice 'fiscal_periods: every tenant is fully covered by open periods for 2027 and 2028 — coverage: %', _cover;
end $$;

COMMIT;
