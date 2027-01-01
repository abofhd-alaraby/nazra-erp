-- ============================================================================
--  تراجع عن 20270101100100_posting_account_purchase_discount_backfill
--  **الخطوة ١ من ٢** — دي أول خطوة في تراجع الحزمة.
--
--  **مسار التنفيذ المعتمد (اقرأه قبل أي حاجة):** الملف ده مش ميجريشن. رانر
--  الميجريشنز بيطبّق `supabase/migrations/` بس، ومابيشوفش `supabase/rollbacks/`.
--  ولو حطيته في مسار الميجريشنز، الـ`BEGIN;`/`COMMIT;` بتاعه بيلغي معاملة
--  الرانر: اتقاس فعلاً — تشغيل الملف داخل معاملة رانر بيطبع
--  `WARNING: there is already a transaction in progress` وبعدها
--  `there is no transaction in progress`، يعني الملف قفل معاملة الرانر بدري
--  (ونفس الحادثة اللي قاعدة self-check رقم ٥ موجودة عشانها).
--  **المسار المعتمد: سكربت مشغّل بينفّذه المشغّل بـ`psql -v ON_ERROR_STOP=1 -f`،
--  ملف ورا ملف، بالترتيب ١ من ٢ ثم ٢ من ٢.** كل ملف بيفتح معاملته ويقفلها بنفسه.
--  **اختبار القابلية للعكس (مش إصلاح للتراجع — إعادة التطبيق مسار منفصل)**
--  على بناء محلي: خطوة ١ ثم خطوة ٢ ⇒ القيد رجع ١٤ مفتاح،
--  `private.posting_keys()` اتشالت، جدولا السجل اتشالوا، صفر صف PURCHASE_DISCOUNT؛
--  وبعدها إعادة تطبيق الحزمتين ⇒ القيد ١٥ مفتاح، وشركة جديدة بتتجهّز بـ٥ مفاتيح.

--  ترتيب التنفيذ (اقرأه من هنا مش من ترتيب الأسماء):
--    الخطوة ١ من ٢ ← الملف ده: يشيل صفوف الحزمة ويرجّع دالة الزر القديمة.
--    الخطوة ٢ من ٢ ← تراجع 20270101100000: يرجّع القيد ١٤ مفتاح ويشيل الكتالوج.
--  الترتيب الأبجدي لأسماء الملفات **مش** ترتيب التنفيذ: رقم الميجريشن بيربط كل
--  تراجع بملفه، وعلامة «١ من ٢ / ٢ من ٢» هي اللي بتحدد الترتيب.
--  السبب: القيد بيرجع ١٤ مفتاح في الخطوة ٢، والقيد بيرفض صفوف PURCHASE_DISCOUNT
--  — فلو الصفوف لسه موجودة الخطوة ٢ هتفشل.
--
--  **الرجوع الكامل مش حالة سليمة**: بعد الخطوتين، تجهيز أي شركة جديدة بيرجع
--  يفشل على posting_account_map_key_chk (نفس العيب اللي الحزمة بتقفله) لحد ما
--  الحزمة تتطبق تاني. الرجوع مقصود بيه إلغاء الحزمة، مش حالة تشغيل.
--
--  اللي بيترجع:
--   ١) صفوف posting_account_map اللي **الحزمة كتبتها بس** — المسجّلة في
--      private.posting_map_backfill_log (شركة · مفتاح · حساب). مش كل صف بالمفتاح.
--   ٢) ensure_logistics_posting_accounts ترجع تعريف main **مطابقًا إلا سطرًا
--      واحدًا مقصودًا**: `_normal::balance_type` بدل `_normal::normal_balance_type`
--      — الاسم التاني مش نوع موجود (نص main نفسه بيرجّع 42704 عليه:
--      type "normal_balance_type" does not exist). المرجع: **20260506052159:1-57**
--      — ٥٧ سطر خام في الملف، منها سطرا المنح (REVOKE/GRANT) في ٥٦ و٥٧،
--      والاستعادة بتشملهم بنفس النص.
--      **الأرقام بتقيس حاجات مختلفة، وكل واحد مكتوب صريح:**
--       · ٥٧ = أسطر الملف المرجعي خام · ٥٠ = غير الفاضي منه (٥٧ − ٧ أسطر فاضية).
--       · ٤٨ = أسطر نص الدالة (من `CREATE OR REPLACE` لـ`END $$;`) غير الفاضية،
--         **مع** الـ٥ تعليقات.
--       · ٤٣ = كود الدالة بعد حذف الـ٥ تعليقات (٤٨ − ٥) — وده **مدى المقارنة**
--         اللي اتعملت: كل الأسطر دي اتقارنت بعد تطبيع المسافات، والفرق سطر واحد.
--      يعني ٤٣ مش «التعريف كله ٤٣ سطر» و٤٨ مش عدد أسطر الملف. والفحص (٢ب) بعد
--      الإنشاء بيمنع رجوع الاسم الغلط.
--   ٣) private.ensure_logistics_posting_accounts_for وprivate.ensure_posting_map_for_tenant
--      بيتشالوا.
--   ٤) جدولا السجل private.posting_map_backfill_log وprivate.posting_map_failure_log
--      بيتشالوا.
--
--  الرفض (مش العدّ والمتابعة) — تلات شروط، ونطاقهم نفس نطاق الصفوف اللي الرجوع
--  بيمسّها، مش أضيق منه:
--   (أ) أي صف سجّلته الحزمة واتغيّر بعدها (الخريطة عند نفس الشركة/المفتاح بقت
--       على حساب تاني) ⇒ الصف بقى كتابة مصدر تاني ⇒ رفض بالاسم.
--   (ب) أي صف PURCHASE_DISCOUNT مش مسجّل في السجل ⇒ رفض بالاسم.
--   (ج) **أي نشاط محاسبي على الحساب بعد ما الحزمة كتبت الربط** ⇒ رفض بالاسم.
--       القاعدة بالظبط (نفس اللي الكود بيعمله، ومفيش أضيق منها):
--         **أي سطر في journal_entries على الحساب اللي الربط بيشاور عليه، لقيد
--         `created_at` بتاعه ≥ وقت كتابة الربط، لنفس الشركة** — مرحّل أو مسودة،
--         أي `source_type`، ومن غير أي شرط على document_posting_log.
--       حالتان كمان في الكود، مكتوبين هنا صريح:
--        · **قيد بلا شركة** (`journals.tenant_id is null`) بيتحسب كذلك ⇒ رفض.
--        · **تاريخ القيد** = `coalesce(journals.created_at, journals.journal_date)`:
--          لو `created_at` غايب، `journal_date` هو البديل في المقارنة.
--       يعني الرفض على مستوى **(الشركة · الحساب · الزمن)**، **مش** على مستوى
--       «مستند بيعتمد على المفتاح». نشاط شراء عادي على نفس الحساب بعد الحزمة
--       بيفرّض الرفض كمان.
--       **السبب سياسة تحفّظ، مش كسر مؤكد**: الكود مابيثبتش إن القيد ده هيكسر
--       لو الربط اتشال — الحساب بيفضل موجود بعد الحذف. اللي بيتثبت: **فيه نشاط
--       محاسبي على نفس الحساب بعد ما الحزمة كتبت الربط**، والاحتياط إننا مانشيلش
--       الربط من تحت نشاط زي ده. الرفض مقصود ومتحفّظ، ومش ادعاء بوجود كسر.
--       ملاحظة أمانة: الوصف القديم هنا كان بيقول «قيد مرحّل أو سطر في
--       document_posting_log» — أضيق من الكود. اتوحّد على القاعدة اللي فوق،
--       والسلوك مااتضيّقش.
--  وده نتيجة عملية مقصودة: **وجود رابط بالمفتاح غير مسجّل وقت تشغيل التراجع
--  بيمنع الرجوع** لحد ما يتراجع عن الصف ده أو يتسجل مصدره — مش افتراض مهلة.
--
--  الحالة الوسيطة (موثّقة صريح، وصلاحيتها **مش مقيسة**): لو الملف ده نجح
--  والخطوة ٢ رفضت — لأي صف PURCHASE_DISCOUNT ظهر بين الخطوتين — تبقى القاعدة في
--  حالة: دالة الزر رجعت لنسخة main، وجداول السجل اتشالت، والقيد لسه ١٥ مفتاح،
--  والكتالوج موجود ومش بيستخدمه حد. المسار اللي بيكمّل التراجع: **شيل الصفوف
--  الغريبة** ثم الخطوة ٢. **إعادة تطبيق الحزمة مسار منفصل**: بترجّع القيد ١٥
--  وبتغيّر الحالة، وبتخلّي الأثر القديم مش مطابق — مش إكمال للتراجع ومش إصلاح ليه.
--  **سجل التراجع بيتعمل في الملف ده** (`private.posting_package_rollback`، بند ٠
--  تحت) وبيتكتب فيه صف الخطوة ١ هنا. صف **الخطوة ٢** هو اللي بيتكتب في ٢ من ٢،
--  والحالة الوسيطة والملاحظات المفصّلة في رأس ٢ من ٢.
--
--  اللي مابيرجعش — مكتوب صريح: الحسابات اللي الحزمة أنشأتها في chart_of_accounts
--  (1.1.4 · 1.1.6 · 2.1.5 · 4.2.2) بتفضل. حساب مش مستخدم مالوش أثر محاسبي، وحذفه
--  بيسحب مرجع من أي قيد اتعمل عليه بعد كده. رجوع بيانات كامل قرار منفصل.
--  ════════════════════════════════════════════════════════════════════════════
--  عقد الخروج (مطبّق في الكود؛ الجدول ده مرجع المشغّل)
--
--   النجاح = exit 0 + سطر واحد على stdout بالشكل `ROLLBACK_RESULT: <STATE>`.
--   الفشل/الرفض = exit 3 (مع `psql -v ON_ERROR_STOP=1`) + SQLSTATE من الجدول
--   (بيظهر بالكود لو شغّلت بـ`\set VERBOSITY verbose`: `ERROR:  RB101: ...`).
--
--   حالات النجاح (exit 0):
--     STEP1_DONE              الخطوة ١ نفّذت التراجع في التشغيل ده
--     STEP2_DONE              الخطوة ٢ نفّذت التراجع في التشغيل ده
--     STEP2_ALREADY_COMPLETE  الخطوة ٢ كانت اتنفّذت قبل كده — مفيش كتابة جديدة
--
--   أكواد الخطوة ١ (exit 3):
--     RB100  public.posting_account_map مش موجود
--     RB101  private.posting_map_backfill_log مش موجود — الحزمة مش مطبقة أو
--            سجلها اتشال. **لو الخطوة ١ نفّذت قبل كده، سجلها اتشال بنفس الخطوة**:
--            ساعتها ما تعيدش الخطوة ١ — اكمل بالخطوة ٢.
--     RB102  صف سجّلته الحزمة اتغيّر بعدها (الخريطة بقت على حساب تاني)
--     RB103  صف PURCHASE_DISCOUNT مش مسجّل في سجل الحزمة (كتابة مصدر تاني)
--     RB104  نشاط محاسبي على الحساب بعد ما الحزمة كتبت الربط
--     RB105  التعريف المستعاد فيه `normal_balance_type` (نوع مش موجود في السكيما)
--     RB106  التعريف المستعاد مش بيسقط طبيعة الحساب على `balance_type`
--
--   أكواد الخطوة ٢ (exit 3):
--     RB200  public.posting_account_map مش موجود
--     RB211  سجل التراجع private.posting_package_rollback مش موجود
--     RB201  السجل موجود وفاضي — **مفيش دليل على محاولة** (مفيش أي صف)
--     RB204  صف الخطوة ١ موجود **بلا run_id** لأن سجل التعبئة كان فاضي وقتها:
--            **المحاولة مسجّلة ومفيش روابط مسجّلة** — وده مش «مفيش محاولة».
--            (الحالتان متفرّقتين: RB201 = مفيش صف · RB204 = فيه صف بلا معرّف)
--     RB202  آخر صف للحزمة مش 1 ولا 2 (حالة غير متسقة — تدخل يدوي)
--     RB203  مفيش `nazra.rollback_expected_run` (المدخل الإلزامي ناقص)
--     RB205  المعرّف المتوقع مش المعرّف المسجّل في الخطوة ١
--     RB206  بصمة الكائنات اتغيّرت بعد الخطوة ١
--     RB207  آثار الخطوة ١ لسه موجودة (تراجع التعبئة مش مكتمل)
--     RB208  صف PURCHASE_DISCOUNT موجود قبل الخطوة ١ (مصدر تاني)
--     RB209  صف PURCHASE_DISCOUNT اتعمل بعد الخطوة ١
--     RB210  صف الخطوة ١ مش حامل بصمة الكائنات
--
--   أي ERROR بكود تاني أو بنص مختلف = فشل غير مصنّف: وقّف، وماتكمّلش الخطوة
--   اللي بعدها.
--
--  ════════════════════════════════════════════════════════════════════════════
--  اللي **مش متحقق** و**مش مقيس** (مكتوب صريح، مش مسكوت عنه):
--  **الأرقام دي إفادة فريق، مش تنفيذ مستقل** — بالحرف:
--   · «صفر اختلاف» على تشغيلين متتاليين في نفس الجلسة بلا نشاط بينهما = **إفادة
--     فريق على صفوف وحقول كتالوج مختارة**، مش إثبات شامل لانعدام الأثر.
--   · **بصمة التعريفات مش بتثبت منح ولا بايتات ولا حالة كل كائن.**
--   · **إعادة التطبيق مسار منفصل** — مش إكمال للتراجع ومش إصلاح ليه.
--   · **غير مثبت**: التوافق النهائي على القاعدة المنشورة · الحالة الوسيطة ·
--     التزامن · النسخة الاحتياطية · بيانات شركات فعلية · البايتات المنفذة.
--   · كل القياس على بناء محلي من ملفات المستودع على Postgres 16 — مش قراءة
--     للقاعدة المنشورة.
--   · **ربط مسار المعرّف مش متحقق**: مفيش ربط بين `run_id` وبين ملف أو مسار
--     تنفيذ بعينه. المقارنة نصّية مع اللي الخطوة ١ سجّلته — يعني المعرّف بيثبت
--     «نفس القيمة»، مش «نفس التنفيذ».
--   · **البصمة بتغطي تعريفات، مش بايتات**: مش بتغطي بايتات ملفات التراجع نفسها
--     ولا المنح (`GRANT`/`REVOKE`) ولا `COMMENT`. التفاصيل في رأس ٢ من ٢.
--   · **مش مقيس**: تنفيذ الخطوتين بالتوازي · الزمن على قاعدة بحجم إنتاج ·
--     صلاحية الحالة الوسيطة كحالة تشغيل (موثّقة، مش مقيسة).
--   · **CI مابيشغّلش ملفَي التراجع**: `db-gates.yml` بيبني القاعدة من
--     `supabase/migrations/` وبيشغّل بوابة حارس الكتابة، ومفيش أي job بيشغّل
--     `supabase/rollbacks/` ولا `scripts/deploy/self-check.sh`. اللي اتحقق من
--     الملفين ده تشغيل محلي بأمر `psql -f`، والسكربتات والسجلات في وصف الـPR.
--
-- ============================================================================

BEGIN;

-- (٠) سجل التراجع: إثبات إن المرحلة تمّت فعلًا (المرحلة ٢ بتقراه)، وأثر اللي
--     اتحذف (الصفوف والحسابات اللي كانت مربوطة) — بدل ما يضيع مع الجداول اللي
--     بتتشال في الآخر.
create table if not exists private.posting_package_rollback (
  id            bigserial primary key,
  package       text not null,
  step          int  not null check (step in (1, 2)),
  executed_at   timestamptz not null default now(),
  links_deleted int not null default 0,
  detail        jsonb not null default '{}'::jsonb
);
revoke all on private.posting_package_rollback from public, anon, authenticated, service_role;
revoke all on sequence private.posting_package_rollback_id_seq from public, anon, authenticated, service_role;

do $g$
declare
  _foreign int;
  _changed int;
  _detail  text;
  _detail2 text;
  _detail3 text;
  _logged  int := 0;
  _target  int;
  _used    int;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود'
      using errcode = 'RB100';
  end if;

  if to_regclass('private.posting_map_backfill_log') is null then
    raise exception 'ROLLBACK_FAILED: private.posting_map_backfill_log مش موجود — الحزمة مش مطبقة أو اتشال سجلها. مفيش طريقة أعرف بيها اللي الحزمة كتبته.'
      using errcode = 'RB101';
  end if;

  select count(*) into _logged from private.posting_map_backfill_log;

  -- (أ) صفوف الحزمة اللي اتغيّرت بعدها — نطاقها كل صف مسجّل، مش المفتاح الجديد بس
  select count(*), string_agg(format('%s/%s', l.tenant_id, l.posting_key), ', ')
    into _changed, _detail2
    from private.posting_map_backfill_log l
    join public.posting_account_map m
      on m.tenant_id = l.tenant_id
     and m.posting_key = l.posting_key
   where m.account_id <> l.account_id;

  if _changed > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف سجّلته الحزمة اتغيّر بعدها (%). الصف مش من الحزمة (مش مسجّل في سجل التعبئة، أو اتغيّر بعدها) — والتراجع مابيمسحش صفوف مش مسجّلة عنده. راجع الصفوف دي الأول.', _changed, _detail2
      using errcode = 'RB102';
  end if;

  -- (ب) أي صف PURCHASE_DISCOUNT مش مسجّل = مصدر تاني
  select count(*), string_agg(format('%s/%s', m.tenant_id, m.posting_key), ', ')
    into _foreign, _detail
    from public.posting_account_map m
   where m.posting_key = 'PURCHASE_DISCOUNT'
     and not exists (
       select 1 from private.posting_map_backfill_log l
        where l.tenant_id = m.tenant_id
          and l.posting_key = m.posting_key
          and l.account_id = m.account_id);

  if _foreign > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT مش من الحزمة (%). الصف مش من الحزمة (مش مسجّل في سجل التعبئة، أو اتغيّر بعدها) — والتراجع مابيمسحش صفوف مش مسجّلة عنده. راجع الصفوف دي الأول.', _foreign, _detail
      using errcode = 'RB103';
  end if;

  -- (ج) القاعدة بالظبط (المرحلة الأولى) — مكتوبة هنا زي ما الكود بيعملها:
  --     **أي سطر في `journal_entries` على الحساب اللي الربط بيشاور عليه، لقيد
  --     `created_at` بتاعه ≥ وقت كتابة الربط (`l.created_at`)، لنفس الشركة** ⇒
  --     رفض. مرحّل أو مسودة، بأي `source_type`، ووجود سطر في
  --     `document_posting_log` مش شرط (بيستخدم للاسم في الرسالة لو موجود).
  --     السبب **سياسة تحفّظ**، مش اعتماد مثبت: الكود مابيثبتش إن القيد هيتأثر
  --     بحذف الربط (الحساب بيفضل موجود). اللي بيتثبت: فيه نشاط محاسبي على نفس
  --     الحساب بعد ما الحزمة كتبت الربط — ومش بنشيل ربط من تحت نشاط زي ده.
  --     القيد اللي بلا شركة (`journals.tenant_id is null`) بيتحسب كذلك، وتاريخ
  --     القيد = `coalesce(created_at, journal_date)`.
  --     (الوصف القديم كان بيقول «قيد مرحّل» — أضيق من اللي الكود بيعمله؛
  --     اتوحّدوا على القاعدة اللي فوق.)
  select count(*),
         string_agg(format('%s/%s ← %s', l.tenant_id, l.posting_key,
                           coalesce(d.doc, 'journal:' || j.id::text)), ', ')
    into _used, _detail3
    from private.posting_map_backfill_log l
    join public.journal_entries je on je.account_id = l.account_id
    join public.journals j on j.id = je.journal_id
    left join lateral (
      select dp.document_type || ':' || dp.document_id::text as doc
        from public.document_posting_log dp
       where dp.journal_id = j.id
       limit 1
    ) d on true
   where (j.tenant_id = l.tenant_id or j.tenant_id is null)
     and coalesce(j.created_at, j.journal_date::timestamptz) >= l.created_at;

  if _used > 0 then
    raise exception 'ROLLBACK_REFUSED: % ربط من الحزمة عليه نشاط محاسبي بعد ما الحزمة كتبته (%). القاعدة: أي سطر قيد على نفس الحساب، لقيد تاريخه (created_at، أو journal_date لو غايب) ≥ وقت كتابة الربط، لنفس الشركة — مرحّل أو مسودة، وقيد بلا شركة بيتحسب كذلك. الرفض **سياسة تحفّظ**: مفيش إثبات إن حذف الربط هيكسر القيد، بس مش بنشيل ربط من تحت نشاط محاسبي — راجع النشاط ده الأول.', _used, _detail3
      using errcode = 'RB104';
  end if;

  select count(*) into _target
    from public.posting_account_map m
    join private.posting_map_backfill_log l
      on l.tenant_id = m.tenant_id
     and l.posting_key = m.posting_key
     and l.account_id = m.account_id;

  raise notice 'ROLLBACK (خطوة ١ من ٢): % صف مسجّل في السجل · % صف هيتشال من posting_account_map', _logged, _target;
end
$g$;

-- (١) صفوف الحزمة بس — والحذف بيتسجل قبل ما جداول السجل تتشال
with gone as (
  delete from public.posting_account_map m
   using private.posting_map_backfill_log l
   where m.tenant_id = l.tenant_id
     and m.posting_key = l.posting_key
     and m.account_id = l.account_id
  returning m.tenant_id, m.posting_key, m.account_id
)
insert into private.posting_package_rollback (package, step, links_deleted, detail)
select '20270101_posting_map', 1, count(*),
       jsonb_build_object(
         'deleted_links', coalesce(jsonb_agg(jsonb_build_object(
            'tenant_id',  tenant_id,
            'posting_key', posting_key,
            'account_id', account_id)), '[]'::jsonb),
         -- المحاولة: run_id **من أحدث صف في سجل التعبئة** (order by created_at
         -- desc, id desc) — مش من محاولة كل صف محذوف، ومش اسم حزمة ثابت. يعني
         -- لو الصفوف المحذوفة اتكتبت في أكتر من محاولة، المسجّل هو الأخيرة بس.
         -- لو السجل فاضي، بتتسجل null صريح.
         'backfill_run', (select l.run_id::text from private.posting_map_backfill_log l
                            order by l.created_at desc, l.id desc limit 1),
         -- إصداري الملفين اللي التراجع ده بيخصهم
         'package_files', jsonb_build_array('20270101100000_posting_account_key_catalog',
                                            '20270101100100_posting_account_purchase_discount_backfill'),
         'accounts_not_restored', true)
  from gone;

-- (٢) تعريف main — إلا سطرًا واحدًا مقصودًا (اسم النوع؛ شوف بند ٢ في الرأس)
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END $$;

REVOKE EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() TO authenticated;

-- (٢ب) فحص التعريف المستعاد: الدالة دي بتنشئ حسابات جديدة، فاسم النوع اللي
--      بتسقط عليه لازم يكون نوع موجود في السكيما. نسخة main فيها
--      `_normal::normal_balance_type` — و`normal_balance_type` **مش نوع موجود**
--      (النوع `balance_type`، 20260203063444:7؛ والفرق موثّق في
--      manifest 20261228210000 سطر ٦٤: العمود ده موجود في نسخة القياس مش في
--      المنشورة). التعريف المستعاد هنا بيسقط على `balance_type`، والفحص ده بيمنع
--      رجوع الاسم الغلط تاني بأي نسخة قديمة.
do $v$
declare
  _body text;
begin
  _body := pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure);

  if position('normal_balance_type' in _body) > 0 then
    raise exception 'ROLLBACK_FAILED: التعريف المستعاد فيه اسم نوع مش موجود في السكيما (normal_balance_type) — الصح balance_type'
      using errcode = 'RB105';
  end if;
  if position('_normal::balance_type' in _body) = 0 then
    raise exception 'ROLLBACK_FAILED: التعريف المستعاد مش بيسقط طبيعة الحساب على balance_type'
      using errcode = 'RB106';
  end if;

  raise notice 'ROLLBACK (خطوة ١ من ٢): التعريف المستعاد بيسقط على balance_type (مش normal_balance_type)';
end
$v$;

-- (٢ج) بصمة الكائنات اللي الخطوة ٢ هتقارنها: تعريف القيد + كتالوج المفاتيح +
--      دالة الزر المستعادة. بتتحسب **بعد** الاستعادة، فبتوصف الحالة اللي الخطوة ١
--      سلّمتها بالظبط. لو أي حاجة فيهم اتغيّرت قبل الخطوة ٢ (إعادة تطبيق الحزمة،
--      محاولة تانية، تعديل يدوي) البصمة ماب تتطابقش والخطوة ٢ بترفض.
do $fp$
declare
  _fp text;
  _run text;
begin
  select md5(
           coalesce((select pg_get_constraintdef(oid) from pg_constraint
                      where conname = 'posting_account_map_key_chk'
                        and conrelid = 'public.posting_account_map'::regclass), '') || '|' ||
           coalesce((select pg_get_functiondef('private.posting_keys()'::regprocedure)), '') || '|' ||
           coalesce((select pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure)), '')
         ) into _fp;

  select l.run_id::text into _run from private.posting_map_backfill_log l
   order by l.created_at desc, l.id desc limit 1;

  update private.posting_package_rollback
     set detail = detail || jsonb_build_object('fingerprint', _fp, 'backfill_run', _run)
   where package = '20270101_posting_map' and step = 1;

  raise notice 'ROLLBACK (خطوة ١ من ٢): بصمة الكائنات % · محاولة التعبئة %', _fp, coalesce(_run, '(مفيش صفوف)');
end
$fp$;

-- (٣) الدالتان اللي الحزمة ضافتها
DROP FUNCTION if exists private.ensure_posting_map_for_tenant(uuid);
DROP FUNCTION if exists private.ensure_logistics_posting_accounts_for(uuid);

-- (٤) جدولا السجل
DROP TABLE if exists private.posting_map_backfill_log;
DROP TABLE if exists private.posting_map_failure_log;

-- (٤ب) فحص بعدي **قبل COMMIT**: الخطوة ١ نتيجتها ثابتة، والفحص ده بيقابلها
--      شرطًا شرطًا. أي اختلاف = رفض قبل التثبيت، مش إعلان نجاح.
--      ملاحظة: `private.posting_keys()` بيتشال في الخطوة ٢، مش هنا.
do $post$
declare
  _proc  int;
  _body  text;
  _mark  int;
  _left  int;
  _n     int;
begin
  select count(*) into _proc
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private'
     and p.proname in ('ensure_posting_map_for_tenant', 'ensure_logistics_posting_accounts_for');
  if _proc <> 0 then
    raise exception 'ROLLBACK_FAILED: الفحص البعدي: % دالة من دوال الحزمة لسه موجودة في private. مفيش COMMIT.', _proc
      using errcode = 'RB107';
  end if;

  if to_regclass('private.posting_map_backfill_log') is not null
     or to_regclass('private.posting_map_failure_log') is not null then
    raise exception 'ROLLBACK_FAILED: الفحص البعدي: جدول من جداول سجل الحزمة لسه موجود. مفيش COMMIT.'
      using errcode = 'RB107';
  end if;

  _body := pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure);
  if position('normal_balance_type' in _body) > 0 or position('_normal::balance_type' in _body) = 0 then
    raise exception 'ROLLBACK_FAILED: الفحص البعدي: التعريف المستعاد مش على balance_type. مفيش COMMIT.'
      using errcode = 'RB107';
  end if;

  select count(*) into _mark
    from private.posting_package_rollback r
   where r.package = '20270101_posting_map' and r.step = 1 and r.detail ? 'fingerprint';
  if _mark <> 1 then
    raise exception 'ROLLBACK_FAILED: الفحص البعدي: وصف الخطوة ١ مش موجود أو مش حامل بصمة (% صف). مفيش COMMIT.', _mark
      using errcode = 'RB107';
  end if;

  select count(*) into _left
    from private.posting_package_rollback r
    cross join lateral jsonb_array_elements(r.detail->'deleted_links') e
    join public.posting_account_map m
      on m.tenant_id = (e->>'tenant_id')::uuid
     and m.posting_key = e->>'posting_key'
     and m.account_id = (e->>'account_id')::uuid
   where r.package = '20270101_posting_map' and r.step = 1;
  if _left <> 0 then
    raise exception 'ROLLBACK_FAILED: الفحص البعدي: % ربط مسجّل كمحذوف لسه موجود في posting_account_map. مفيش COMMIT.', _left
      using errcode = 'RB107';
  end if;

  select coalesce(jsonb_array_length(detail->'deleted_links'), 0) into _n
    from private.posting_package_rollback
   where package = '20270101_posting_map' and step = 1
   order by id desc limit 1;
  raise notice 'ROLLBACK (خطوة ١ من ٢): الفحص البعدي عدّى — صفر أثر للحزمة، الدالة المستعادة على balance_type، و% ربط مسجّل اتشال فعلًا.', _n;
end
$post$;

COMMIT;

-- (٥) نتيجة آلية **بعد COMMIT**: بتقرا الحالة المثبّتة فعلًا في القاعدة، مش توكن.
select case
         when (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                where n.nspname = 'private'
                  and p.proname in ('ensure_posting_map_for_tenant', 'ensure_logistics_posting_accounts_for')) = 0
              and to_regclass('private.posting_map_backfill_log') is null
              and to_regclass('private.posting_map_failure_log') is null
              and position('normal_balance_type' in pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure)) = 0
              and position('_normal::balance_type' in pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure)) > 0
              and exists (select 1 from private.posting_package_rollback r
                           where r.package = '20270101_posting_map' and r.step = 1)
           then 'ROLLBACK_RESULT: STEP1_DONE'
         else 'ROLLBACK_RESULT: STEP1_UNVERIFIED'
       end as rollback_result;

-- (٦) بوابة أمان بعد COMMIT: البيانات مثبّتة، والرسالة بتقول ده صريح.
do $s$
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'private'
         and p.proname in ('ensure_posting_map_for_tenant', 'ensure_logistics_posting_accounts_for')) <> 0
     or to_regclass('private.posting_map_backfill_log') is not null
     or to_regclass('private.posting_map_failure_log') is not null
     or position('normal_balance_type' in pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure)) > 0
     or not exists (select 1 from private.posting_package_rollback r
                     where r.package = '20270101_posting_map' and r.step = 1) then
    raise exception 'ROLLBACK_FAILED: الحالة بعد COMMIT مش مطابقة لنتيجة الخطوة ١. البيانات مثبّتة (COMMIT حصل) — راجع الحالة الفعلية. مفيش نجاح مثبت.'
      using errcode = 'RB108';
  end if;
end
$s$;
