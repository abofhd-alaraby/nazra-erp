-- ============================================================================
--  تراجع عن 20270101100000_posting_account_key_catalog
--  **الخطوة ٢ من ٢** — دي تاني وآخر خطوة في تراجع الحزمة.
--
--  ترتيب التنفيذ (اقرأه من هنا مش من ترتيب الأسماء):
--    الخطوة ١ من ٢ ← تراجع 20270101100100: يشيل صفوف الحزمة ويرجّع دالة الزر.
--    الخطوة ٢ من ٢ ← الملف ده: يرجّع القيد ١٤ مفتاح ويشيل الكتالوج.
--  الترتيب الأبجدي لأسماء الملفات **مش** ترتيب التنفيذ.
--
--  **الرجوع الكامل مش حالة سليمة**: بعد الملف ده، تجهيز أي شركة جديدة بيرجع
--  يفشل على posting_account_map_key_chk — نفس العيب اللي الحزمة بتقفله — لحد ما
--  الحزمة تتطبق تاني. الرجوع مقصود بيه إلغاء الحزمة، مش حالة تشغيل.
--
--  الرفض: لو لسه فيه أي صف PURCHASE_DISCOUNT (يعني الخطوة ١ مااتنفذتش أو اتخطت)
--  الملف بيقف ويقول العدد، بدل ما القيد الجديد يفشل برسالة غامضة. **وجود رابط
--  بالمفتاح غير مسجّل وقت تشغيل التراجع بيمنع الرجوع** — نتيجة عملية مقصودة،
--  مش افتراض مهلة.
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
  _n int;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود';
  end if;

  select count(*) into _n from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  if _n > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT لسه موجود — القيد بـ١٤ مفتاح هيرفضهم. نفّذ الخطوة ١ من ٢ (تراجع 20270101100100) الأول.', _n;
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
