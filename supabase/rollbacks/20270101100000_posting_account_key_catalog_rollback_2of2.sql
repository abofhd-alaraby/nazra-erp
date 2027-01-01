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
--  **الرجوع الكامل مش حالة سليمة**: بعد الملف ده، تجهيز أي شركة جديدة بيرجع
--  يفشل على posting_account_map_key_chk — نفس العيب اللي الحزمة بتقفله — لحد ما
--  الحزمة تتطبق تاني. الرجوع مقصود بيه إلغاء الحزمة، مش حالة تشغيل.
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
--  الحالة الوسيطة (موثّقة صريح): الخطوة ١ ممكن تنجح والخطوة ٢ ترفض — لو صف
--  PURCHASE_DISCOUNT ظهر بين الخطوتين من مصدر تاني. ساعتها القاعدة في حالة:
--  دالة الزر رجعت لنسخة main، وجداول السجل اتشالت، والقيد لسه ١٥ مفتاح، والكتالوج
--  لسه موجود ومش بيستخدمه حد. حالة قابلة للإصلاح: شيل/سجّل الصف الغريب وكمّل
--  الخطوة ٢، أو أعد تطبيق الحزمة (الميجريشنين idempotent). التجهيز شغّال في
--  الحالتين لأن القيد لسه ١٥.
--
--  اللي بيترجع:
--   ١) posting_account_map_key_chk يرجع نص تعريف main بالحرف — ١٤ مفتاح بنفس
--      صياغة 20261230071000:99 (ARRAY[...]::text مع 'AP'::text).
--   ٢) تعليق القيد اللي الحزمة ضافته بيتشال (COMMENT ... IS NULL).
--   ٣) private.posting_keys() بتتشال.
--
--  مابيلمسش أي صف بيانات: صفوف PURCHASE_DISCOUNT بتتشال في الخطوة ١.
-- ============================================================================

BEGIN;

do $g$
declare
  _n      int;
  _left   text[] := '{}';
  _body   text;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود';
  end if;

  -- (أ) اكتمال الخطوة ١: مفيش أثر من دوال/جداول الحزمة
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
    raise exception 'ROLLBACK_REFUSED: تراجع التعبئة (الخطوة ١ من ٢) مش مكتمل — لسه موجود: %. نفّذ تراجع 20270101100100 الأول واتأكد إنه نجح.', array_to_string(_left, ' · ');
  end if;

  -- (ب) مفيش صف بالمفتاح
  select count(*) into _n from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  if _n > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT لسه موجود — القيد بـ١٤ مفتاح هيرفضهم.', _n;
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

COMMIT;
