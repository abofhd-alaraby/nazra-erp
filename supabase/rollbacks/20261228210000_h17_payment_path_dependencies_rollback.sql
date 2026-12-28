-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 889522e9dea636a03c21e9fdc2a8e0e7023791a13bf566177d59595f3f3e6249

-- رجوع الحزمة H17 — حذف باقي سلسلة مسار الدفع
--
-- تحذير: على المنشورة ده **بيبطّل مسار الدفع**: الدفعة النقدية هتفشل (الدالة مش موجودة)،
-- وحركة الخزنة مابقتش تتسجل، ودفعة على عميل مختلف عن عميل الفاتورة بقت بتعدي.
-- الحزمة كانت CREATE OR REPLACE/IF NOT EXISTS لعناصر موجودة، فالحذف مش رجوع لحالة سابقة،
-- ده إزالة قدرة. استخدمه على قاعدة مبنية من الريبو للتحقق من إن الحزمة هي اللي بتضيفهم.
-- مفيش بيانات بتضيع: الدوال والفهرس مابيخزّنوش صفوف (الفهرس بيتبني تاني لو رجع).

DO $$ BEGIN
  RAISE NOTICE 'H17 rollback | db=% | user=%', current_database(), current_user;
END $$;

DROP TRIGGER IF EXISTS trg_guard_payment_customer_matches_invoice ON public.payments;
DROP TRIGGER IF EXISTS trg_sync_payment_cash_movement ON public.payments;
DROP FUNCTION IF EXISTS public.guard_payment_customer_matches_invoice();
DROP FUNCTION IF EXISTS public.sync_payment_cash_movement();
DROP FUNCTION IF EXISTS public._assert_cash_register(p_tenant uuid, p_register uuid);
DROP INDEX IF EXISTS public.uq_cash_tx_payment_ref;

DO $$
DECLARE
  v_left int;
BEGIN
  SELECT count(*) INTO v_left
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname IN ('_assert_cash_register','guard_payment_customer_matches_invoice','sync_payment_cash_movement');
  IF v_left <> 0 THEN
    RAISE EXCEPTION 'H17 ROLLBACK FAILED: % دالة لسه موجودة', v_left;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname IN ('trg_guard_payment_customer_matches_invoice','trg_sync_payment_cash_movement') AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H17 ROLLBACK FAILED: تريجر لسه موجود';
  END IF;
  RAISE NOTICE 'H17 ROLLBACK VERIFY | functions_left=0 triggers_left=0';
END $$;
