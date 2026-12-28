-- رجوع الحزمة H10 — حذف دالتَي مسار الدفع
--
-- تحذير: على قاعدة المنشورة تشغيل الملف ده **بيمسح مسار الدفع بالكامل** — process-payment
-- هيرجع بخطأ «function does not exist»، وشاشة تحصيل الدفعات هتتوقف. الحزمة الأصلية كانت
-- CREATE OR REPLACE لدالتين موجودتين، فحذفهم مش رجوع لحالة سابقة، ده إزالة قدرة.
-- استخدمه فقط على قاعدة مبنية من الريبو للتحقق من إن الحزمة هي اللي بتضيف المسار.
-- مفيش بيانات بتضيع: الدوال مابتخزّنش صفوف.

DO $$ BEGIN
  RAISE NOTICE 'H10 rollback | db=% | user=%', current_database(), current_user;
END $$;

DROP FUNCTION IF EXISTS public.create_payment_posted(p_payload jsonb);
DROP FUNCTION IF EXISTS public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid);

DO $$
DECLARE
  v_left int;
BEGIN
  SELECT count(*) INTO v_left FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname IN ('create_payment_posted', '_payment_row_and_journal');
  IF v_left <> 0 THEN
    RAISE EXCEPTION 'H10 ROLLBACK FAILED: % دالة لسه موجودة', v_left;
  END IF;
  RAISE NOTICE 'H10 ROLLBACK VERIFY | functions_left=%', v_left;
END $$;
