-- ============================================================================
--  تراجع عن 20270101100000_posting_account_key_catalog
--  **الخطوة ٢ من ٢** — دي تاني وآخر خطوة في تراجع الحزمة.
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
--  **الدورة كاملة مقيسة** على بناء محلي: خطوة ١ ثم خطوة ٢ ⇒ القيد رجع ١٤ مفتاح،
--  `private.posting_keys()` اتشالت، جدولا السجل اتشالوا، صفر صف PURCHASE_DISCOUNT؛
--  وبعدها إعادة تطبيق الحزمتين ⇒ القيد ١٥ مفتاح، وشركة جديدة بتتجهّز بـ٥ مفاتيح.

--  ترتيب التنفيذ (اقرأه من هنا مش من ترتيب الأسماء):
--    الخطوة ١ من ٢ ← تراجع 20270101100100: يشيل صفوف الحزمة ويرجّع دالة الزر.
--    الخطوة ٢ من ٢ ← الملف ده: يرجّع القيد ١٤ مفتاح ويشيل الكتالوج.
--  الترتيب الأبجدي لأسماء الملفات **مش** ترتيب التنفيذ.
--
--  **الرجوع الكامل مش حالة سليمة — ومتوافقته مقاسة**: بعد الملف ده، دالة الزر
--  المستعادة (اللي بتكتب PURCHASE_DISCOUNT) بترجع `success:false` بـ`23514`
--  على `posting_account_map_key_chk`، وتجهيز أي شركة جديدة بيفشل — نفس عيب main
--  اللي الحزمة بتقفله. يعني الدالة والقيد متوافقين مع بعض في **الخطوة ١ لوحدها**
--  (القيد لسه ١٥)، ومش متوافقين بعد **الخطوتين** — وده متوقع ومقصود: الرجوع
--  بيرجّع حالة main بعيبها، مش حالة تشغيل.
--  **القابلية للعكس**: إعادة تطبيق الحزمتين (idempotent) بترجّع القيد ١٥
--  والتجهيز شغّال — الدورة كاملة مقاسة.
--  **مفيش بوابة بصمة/نسخة احتياطية هنا**: الملف بيتنفّذ بسكربت مشغّل، بره رانر
--  الميجريشنز اللي بيحكم بالبصمة؛ ومفيش نسخة احتياطية بتتعمل تلقائيًا. النسخة
--  الاحتياطية مسؤولية المشغّل قبل التنفيذ.
--
--  **المدخل الإلزامي:** الملف ده محتاج `run_id` المحاولة من المشغّل:
--      psql -v ON_ERROR_STOP=1 \
--        -c "set nazra.rollback_expected_run = '<run_id>'" \
--        -f supabase/rollbacks/20270101100000_posting_account_key_catalog_rollback_2of2.sql
--  الـrun_id **مكانه الباقي**: `detail->>'backfill_run'` في صف الخطوة ١ جوه
--  `private.posting_package_rollback` — جدول سجل التعبئة نفسه بيتشال في الخطوة ١،
--  فمفيش قراءة منه هنا:
--      select detail->>'backfill_run' from private.posting_package_rollback
--       where package = '20270101_posting_map' and step = 1
--       order by id desc limit 1;
--  من غير المدخل ⇒ رفض. اختلافه عن المسجّل ⇒ رفض بالاتنين.
--
--  **حدود البصمة — بالاسم (مش ادعاء تغطية):**
--   · بتغطي **تلات تعريفات في القاعدة** بس: تعريف القيد (مقروء بالاسم **مع تحديد
--     الجدول** `conrelid = public.posting_account_map`)، وجسم
--     `private.posting_keys()`، وجسم `public.ensure_logistics_posting_accounts()`.
--   · **مش بتغطي**: بايتات ملفات التراجع نفسها · المنح (`GRANT`/`REVOKE`) ·
--     تعليق القيد (`COMMENT`) · أي دالة أو كائن تاني.
--   · الأسماء المحفوظة في `package_files` **مجرد نصّين** بيسجّلوا إصداري الملفين
--     اللي التراجع بيخصهم — **مش إثبات إن الإصدار ده هو اللي اتنفّذ**.
--   · مقارنة الـ`run_id` بتتم على **أحدث صف** للخطوة ١ (`order by id desc limit 1`)،
--     و**مش** بتثبت مصدر مستقل، ولا بتربط كل صف متأثر، ولا إصدار الملف.
--     اللي بتثبته: إن المحاولة اللي المشغّل قاصدها هي نفس المحاولة المسجّلة.
--
--  **الشرط المسبق (إثبات، مش استنتاج):** سجل التراجع `private.posting_package_rollback`
--  لازم يكون فيه صف `step = 1` هو آخر صف للحزمة، **وحامل بصمة الكائنات اللي
--  الخطوة ١ سلّمتها** (تعريف القيد + كتالوج المفاتيح + دالة الزر) + **محاولة
--  التعبئة** (`backfill_run`) + **إصداري الملفين**. الملف ده بيعيد حساب البصمة
--  ويقارنها قبل أي حاجة: اختلاف ⇒ رفض. يعني الأثر الأقدم من المحاولة الحالية
--  مايكملش.
--
--  **حدود مكتوبة، مش محلولة:**
--   · صفوف الربط المحذوفة بتتسجل (شركة · مفتاح · حساب)، لكن **الحسابات والأرصدة
--     مابترجعش**، ومفيش جرد بيفرّق بين الحسابات اللي الحزمة أنشأتها والحسابات
--     اللي كانت موجودة.
--   · **الرجوع الكامل بيرجّع حالة أساس مش قابلة لاستخدام زر التجهيز**: القيد ١٤
--     بيرفض PURCHASE_DISCOUNT اللي الدالة المستعادة بتكتبه. الحارس بيرفض الحالة
--     الوسيطة غير المتسقة لكن **مايمنعهاش** من الحدوث، و**إعادة تطبيق الحزمة
--     مش تراجع قابل للاستخدام** — دي إعادة تطبيق، بتغيّر الحالة تاني.
--   · **مفيش اختبار تزامن ولا قفل صريح** في ملفَي التراجع: التراجع بيفترض إن
--     مفيش كتابة متزامنة وقت تنفيذه.
--
--  **توافق النهاية — مانع تشغيلي، والتوثيق متسق معاه:** القيد المستعاد (١٤ مفتاح)
--  **مابيقبلش** `PURCHASE_DISCOUNT` اللي دالة التجهيز المستعادة بتكتبه، فزر
--  الإعداد بيرجّع `23514`. ده مش عيب توثيق، و**مش قابل للإصلاح من غير قرار
--  سلوكي** (تغيير نص الدالة المستعادة أو نص القيد) — فمكتوب ومتساب.
--
--  **اللي مااتقاسش (ومش بيتقدّم كأنه مقيس):**
--   · صلاحية الحالة الوسيطة بين الخطوتين.
--   · الدورة الكاملة على قاعدة فيها بيانات شركات فعلية (اللي اتقاس: بناء محلي).
--   · التزامن وأي قفل أثناء التراجع — مفيش اختبار ومفيش قفل صريح.
--   · النسخة الاحتياطية — مفيش واحدة بتتعمل هنا، ومفيش تحقق من وجودها.
--   · استعادة الحسابات والأرصدة — مابتحصلش أصلًا.
--   · **CI مابيشغّلش ملفَي التراجع** (بيلفّ ويطبّق `supabase/migrations/` بس)،
--     فمفيش فحص آلي بيثبت إنهم شغالين.
--
--  الرفض — شرطان، وكل واحد بيرفض بالاسم:
--   (أ) **تراجع التعبئة (الخطوة ١) ما اكتملش**: أي أثر من الحزمة لسه موجود —
--       الدالتين الداخلية، جدول سجل التعبئة، جدول سجل الفشل، أو دالة الزر لسه
--       بتشاور على الدالة الداخلية. الفحص ده مقصود يثبت الاكتمال مش مجرد غياب
--       صفوف: ممكن مايكونش فيه صف PURCHASE_DISCOUNT ومع ذلك الدوال لسه بتقرا
--       الكتالوج اللي الملف ده هيشيله.
--   (ب) لسه فيه أي صف PURCHASE_DISCOUNT. **وجود رابط بالمفتاح غير مسجّل وقت
--       تشغيل التراجع بيمنع الرجوع** — نتيجة عملية مقصودة، مش افتراض مهلة.
--
--  الحالة الوسيطة (موثّقة صريح، وصلاحيتها **مش مقيسة**): الخطوة ١ ممكن تنجح
--  والخطوة ٢ ترفض — صف PURCHASE_DISCOUNT ظهر بين الخطوتين. ساعتها: دالة الزر
--  رجعت لنسخة main، وجداول السجل اتشالت، والقيد لسه ١٥، والكتالوج موجود ومش
--  بيستخدمه حد. المسار اللي بيكمّل التراجع: **شيل الصفوف دي** ثم الخطوة ٢.
--  إعادة تطبيق الحزمة **مسار منفصل** — بترجّع القيد ١٥ وبتغيّر الحالة، وبتخلي
--  الأثر القديم مش مطابق (البصمة وrun_id هيرفضوا الخطوة ٢ بعدها). **مش إكمال
--  للتراجع ومش إصلاح ليه.**
--
--  اللي بيترجع:
--   ١) posting_account_map_key_chk يرجع نص تعريف main بالحرف — ١٤ مفتاح بنفس
--      صياغة 20261230071000:99 (ARRAY[...]::text مع 'AP'::text).
--   ٢) تعليق القيد اللي الحزمة ضافته بيتشال (COMMENT ... IS NULL).
--   ٣) private.posting_keys() بتتشال.
--
--  مابيلمسش أي صف بيانات: صفوف PURCHASE_DISCOUNT بتتشال في الخطوة ١.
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

-- (٠) حالة تنفيذ الملف: 'PROCEED' أو 'ALREADY_COMPLETE'. جدول مؤقت (بينتهي مع
--     المعاملة) — بلا dynamic SQL، ومقروء بالـSQL العادي.
create temp table if not exists _rb_state (state text) on commit drop;
delete from _rb_state;

do $g$
declare
  _n      int;
  _left   text[] := '{}';
  _body   text;
  _last_step int;
  _detail text;
  _stored_fp text;
  _stored_run text;
  _now_fp text;
  _expected_run text;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود'
      using errcode = 'RB200';
  end if;

  -- (أ) **إثبات** إن الخطوة ١ تمّت — مش استنتاج من غياب آثارها.
  --     سجل التراجع private.posting_package_rollback بيتكتب في الخطوة ١ داخل
  --     معاملتها، وآخر صف ليه لازم يكون `step = 1`. الغياب أو صف خطوة ٢ = رفض.
  if to_regclass('private.posting_package_rollback') is null then
    raise exception 'ROLLBACK_REFUSED: سجل التراجع private.posting_package_rollback مش موجود — مفيش إثبات إن الخطوة ١ من ٢ نُفّذت. الخطوة ٢ مابتستنتجش الاكتمال من غياب الآثار.'
      using errcode = 'RB211';
  end if;

  select r.step into _last_step
    from private.posting_package_rollback r
   where r.package = '20270101_posting_map'
   order by r.id desc
   limit 1;

  if _last_step is null then
    -- (أ) مفيش أي صف: مفيش دليل على محاولة. مابنقولش «مفيش محاولة» — السجل ممكن
    -- يكون فاضي لمحاولة اتعملت وماكتبتش صفوف، والحالتان مش متفرّقين من البيانات
    -- المتاحة هنا.
    raise exception 'ROLLBACK_REFUSED: مفيش دليل على محاولة سابقة — مفيش أي صف في سجل التراجع للحزمة 20270101_posting_map. لو الخطوة ١ ماتنفّذتش، نفّذ تراجع 20270101100100 الأول. (ملاحظة: سجل فاضي ممكن يعني كمان محاولة اتعملت وماكتبتش روابط — الحالتان مش متفرّقين من البيانات المتاحة.)'
      using errcode = 'RB201';
  end if;

  if _last_step = 2 then
    -- (ب) التراجع اكتمل: مش رفض — الملف بيخرج بـexit 0 ومابيعملش صف جديد.
    insert into _rb_state values ('ALREADY_COMPLETE');
    return;
  end if;

  -- من هنا ورايح الحالة PROCEED: الفحوص اللي فوق كلها عدّت.
  insert into _rb_state values ('PROCEED');

  if _last_step <> 1 then
    -- (ج) أي قيمة تانية: حالة غير متسقة.
    raise exception 'ROLLBACK_REFUSED: آخر صف مسجّل للحزمة هو % — حالة غير متسقة (المتوقع 1 أو 2). تدخل يدوي.', _last_step
      using errcode = 'RB202';
  end if;

  -- (أ٢) الأثر ده بتاع **المحاولة الحالية**؟ بنقارن بصمة الكائنات اللي الخطوة ١
  --      سجّلتها بالحالة الحالية: تعريف القيد + كتالوج المفاتيح + دالة الزر.
  --      أي اختلاف يعني إن الكائنات اتغيّرت بعد الخطوة ١ (إعادة تطبيق الحزمة،
  --      محاولة تانية، تعديل يدوي) ⇒ الأثر أقدم من الحالة الحالية ⇒ رفض، مش متابعة.
  select r.detail->>'fingerprint', r.detail->>'backfill_run'
    into _stored_fp, _stored_run
    from private.posting_package_rollback r
   where r.package = '20270101_posting_map' and r.step = 1
   order by r.id desc
   limit 1;

  if _stored_fp is null then
    raise exception 'ROLLBACK_REFUSED: صف الخطوة ١ مش حامل بصمة الكائنات — مفيش طريقة أتأكد إنه لسه بيوصف الحالة الحالية. الخطوة ١ **اتنفّذت خلاص ومش هتتنفّذ تاني** (هي اللي شالت سجل التعبئة). الحالة مش قابلة للاسترجاع بالملفين: **محتاجة تدخل يدوي**، مش إعادة تشغيل.'
      using errcode = 'RB210';
  end if;

  -- (أ٣) المحاولة: run_id متوقع **مدخل إلزامي** من المشغّل، بيتقارن بالمسجّل في
  --      الخطوة ١. مفيش مدخل ⇒ رفض (مفيش تعدية بصمت)، واختلاف ⇒ رفض بالاتنين.
  _expected_run := nullif(current_setting('nazra.rollback_expected_run', true), '');

  if _expected_run is null then
    raise exception 'ROLLBACK_REFUSED: مفيش run_id متوقع. شغّل الملف بـ: -c "set nazra.rollback_expected_run = ''<run_id>''" قبل -f. الـrun_id مكانه صف الخطوة ١: select detail->>''backfill_run'' from private.posting_package_rollback where package = ''20270101_posting_map'' and step = 1 order by id desc limit 1; (سجل التعبئة نفسه اتشال في الخطوة ١، والاستعلام مقيّد باسم الحزمة زي الفاحص بالحرف). من غير المدخل ده مفيش إثبات إن الأثر بتاع المحاولة اللي انت قاصدها.'
      using errcode = 'RB203';
  end if;

  if _stored_run is null then
    raise exception 'ROLLBACK_REFUSED: صف الخطوة ١ مش حامل run_id — **سجل التعبئة كان فاضي وقتها** (مفيش صف واحد)، فمفيش قيمة تتقارن بالمدخل (%). الصياغة الدقيقة: **مفيش دليل على محاولة**، مش «مفيش محاولة» — سجل فاضي ممكن يكون محاولة اتعملت وماكتبتش روابط. الحالتان **مش متفرّقين من البيانات المتاحة**، والقرار هنا إداري مش استنتاج.', _expected_run
      using errcode = 'RB204';
  end if;

  if _expected_run <> _stored_run then
    raise exception 'ROLLBACK_REFUSED: run_id المتوقع % مش المحاولة المسجّلة في الخطوة ١ (%). الأثر بتاع محاولة تانية — الخطوة ١ **اتنفّذت خلاص ومش هتتنفّذ تاني**: استخدم **معرّف المحاولة الصح**، أو الحالة محتاجة **تدخل يدوي**، مش إعادة تشغيل.',
      _expected_run, _stored_run
      using errcode = 'RB205';
  end if;

  select md5(
           coalesce((select pg_get_constraintdef(oid) from pg_constraint
                      where conname = 'posting_account_map_key_chk'
                        and conrelid = 'public.posting_account_map'::regclass), '') || '|' ||
           coalesce((select pg_get_functiondef('private.posting_keys()'::regprocedure)), '') || '|' ||
           coalesce((select pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure)), '')
         ) into _now_fp;

  if _now_fp is distinct from _stored_fp then
    raise exception 'ROLLBACK_REFUSED: بصمة الكائنات اتغيّرت بعد الخطوة ١ (المسجّل % · الحالي %). الأثر أقدم من الحالة الحالية — الخطوة ١ **اتنفّذت خلاص ومش هتتنفّذ تاني**: الحالة **محتاجة تدخل يدوي**، مش إعادة تشغيل.',
      _stored_fp, _now_fp
      using errcode = 'RB206';
  end if;

  -- (أ٢) تأكيد ثانوي: مفيش أثر من دوال/جداول الحزمة
  if to_regprocedure('private.ensure_logistics_posting_accounts_for(uuid)') is not null then
    _left := _left || 'private.ensure_logistics_posting_accounts_for'::text;
  end if;
  if to_regprocedure('private.ensure_posting_map_for_tenant(uuid)') is not null then
    _left := _left || 'private.ensure_posting_map_for_tenant'::text;
  end if;
  if to_regclass('private.posting_map_backfill_log') is not null then
    _left := _left || 'private.posting_map_backfill_log'::text;
  end if;
  if to_regclass('private.posting_map_failure_log') is not null then
    _left := _left || 'private.posting_map_failure_log'::text;
  end if;

  if to_regprocedure('public.ensure_logistics_posting_accounts()') is not null then
    _body := pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure);
    if position('ensure_logistics_posting_accounts_for' in _body) > 0 then
      _left := _left || 'public.ensure_logistics_posting_accounts لسه بتشاور على الدالة الداخلية'::text;
    end if;
  end if;

  if coalesce(array_length(_left, 1), 0) > 0 then
    raise exception 'ROLLBACK_REFUSED: تراجع التعبئة (الخطوة ١ من ٢) مش مكتمل — لسه موجود: %. لو الخطوة ١ ماتنفّذتش، نفّذ تراجع 20270101100100 الأول. ولو اتنفّذت والآثار دي لسه موجودة، دي حالة غير متسقة: إعادة الخطوة ١ مش ممكنة (سجل التعبئة اتشال) — محتاجة تدخل يدوي.', array_to_string(_left, ' · ')
      using errcode = 'RB207';
  end if;

  -- (ب) صفوف PURCHASE_DISCOUNT — مفصّلة بحسب مصدرها:
  --     (ب١) صفوف **قبل** وقت الخطوة ١: مصدر تاني، الرجوع مابيمسحهاش ⇒ رفض.
  --     (ب٢) صفوف **بعد** وقت الخطوة ١: دي كتابة دالة الزر اللي الخطوة ١
  --          استعادتها (هي بتكتب PURCHASE_DISCOUNT، والقيد لسه ١٥ في اللحظة دي).
  --          مفيش مستند بيقرا المفتاح **بترتيب المستودع**، فالحل: تتشال. وإعادة
  --          تطبيق الحزمة مسار منفصل: بترجّع القيد ١٥ وبتغيّر الحالة — مش إكمال
  --          للتراجع ولا إصلاح ليه.
  --          (الرسالة بتقول كده صريح — مش رفض غامض.)
  select count(*), string_agg(format('%s/%s', m.tenant_id, m.posting_key), ', ')
    into _n, _detail
    from public.posting_account_map m
   where m.posting_key = 'PURCHASE_DISCOUNT'
     and m.created_at < (select r.executed_at from private.posting_package_rollback r
                          where r.package = '20270101_posting_map' and r.step = 1
                          order by r.id desc limit 1);
  if _n > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT موجود قبل الخطوة ١ — مصدر تاني، والرجوع مابيمسحهوش (%). راجعه الأول.', _n, _detail
      using errcode = 'RB208';
  end if;

  select count(*) into _n
    from public.posting_account_map m
   where m.posting_key = 'PURCHASE_DISCOUNT'
     and m.created_at >= (select r.executed_at from private.posting_package_rollback r
                           where r.package = '20270101_posting_map' and r.step = 1
                           order by r.id desc limit 1);
  if _n > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT اتعمل بعد الخطوة ١ — دالة الزر اللي الخطوة ١ استعادتها بتكتب المفتاح ده، والقيد اللي الملف ده بيرجّعه (١٤ مفتاح) هيرفضه. مفيش مستند بيقرا المفتاح **بترتيب المستودع**: **شيل الصفوف دي** وبعدها نفّذ الخطوة ٢ — ده المسار اللي بيكمّل التراجع. إعادة تطبيق الحزمة مسار تاني: بترجّع القيد ١٥ وبتغيّر الحالة، ومش إكمال للتراجع.', _n
      using errcode = 'RB209';
  end if;
end
$g$;

-- (١) القيد: نص main بالحرف
ALTER TABLE public.posting_account_map drop constraint if exists posting_account_map_key_chk;
ALTER TABLE public.posting_account_map
  add constraint posting_account_map_key_chk CHECK ((posting_key = ANY (ARRAY['AP'::text, 'AR'::text, 'BANK'::text, 'CASH'::text, 'COGS'::text, 'EXPENSE_DEFAULT'::text, 'GR_IR'::text, 'GR_IR_CLEARING'::text, 'INVENTORY'::text, 'REVENUE'::text, 'SALES_DISCOUNT'::text, 'SALES_RETURNS'::text, 'VAT_PAYABLE'::text, 'VAT_RECEIVABLE'::text])));

-- (٢) تعليق الحزمة
COMMENT ON CONSTRAINT posting_account_map_key_chk ON public.posting_account_map IS NULL;

-- (٣) الكتالوج
DROP FUNCTION if exists private.posting_keys();

-- (٤) تسجيل الخطوة ٢ في سجل التراجع (إثبات للخطوة اللي بعدها، وأثر للمراجعة)
insert into private.posting_package_rollback (package, step, links_deleted, detail)
select '20270101_posting_map', 2, 0,
       jsonb_build_object('constraint_keys', 14, 'catalog_dropped', true)
 where (select state from _rb_state) = 'PROCEED';

-- (٥) نتيجة آلية: سطر واحد على stdout بيفرّق «تم» عن «كان مكتمل».
select case (select state from _rb_state)
         when 'ALREADY_COMPLETE' then 'ROLLBACK_RESULT: STEP2_ALREADY_COMPLETE'
         else 'ROLLBACK_RESULT: STEP2_DONE'
       end as rollback_result;

COMMIT;
