-- 20261225234000_db_layer_guards.sql
--
-- الغرض: نفس عيوب v7–v11 (دفعة/مصروف/حركة خزنة بلا قيد أو بحالة مفتعلة) تتقفل من باب
-- قاعدة البيانات، مش من باب الكود بس. الطبقات اللي فوق بتصلّح المسارات؛ الملف ده بيقفل
-- الباب اللي أي مستخدم مسجّل يقدر يدخل منه مباشرة على الجداول.
--
-- ★ اللي اتقاس قبل الكتابة: RLS على `payments` كانت بتسمح لأي مستخدم عنده payments.create
-- إنه يعمل INSERT مباشر على الجدول (السياسة `Tenant users can create payments`)، والصف
-- بيتسجل **بلا قيد** — يعني المسار القديم اللي v7–v11 بيقفلوه كان لسه مفتوح من الـDB.
-- نفس الحكاية على `cash_transactions` (سياسة `tenant_finance_write` لـadmin/accountant)،
-- وعلى `expenses` (UPDATE بلا أي شرط).
--
-- مبدأ التصميم: كل الكتابات الشرعية بقت بتمر على دوال SECURITY DEFINER مالكها postgres،
-- ودي بتتخطى RLS و`current_user` عندها `postgres` مش `authenticated` — فالقيود دي مش بتلمسها.
--
-- محتوى الملف:
--   ١) منع INSERT المباشر على payments لـauthenticated
--   ٢) منع INSERT المباشر على cash_transactions لـauthenticated (مفيش كاتب عميل شرعي)
--   ٣) expenses: العميل مايحددش الحالة/المعتمد — إجبار pending عند الإدخال، ومنع تغيير الحالة
--   ٤) _has_posted_journal بياخد الشركة صريحة (اختياري) وقفل الدفعة المرحّلة بيمرّرها،
--      فما بقاش يعتمد على سياق الجلسة

BEGIN;

-- ===== ١) payments: مفيش إدخال مباشر =====
DROP POLICY IF EXISTS zzz_no_direct_payment_insert ON public.payments;
CREATE POLICY zzz_no_direct_payment_insert ON public.payments
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (false);

-- ===== ٢) cash_transactions: مفيش إدخال مباشر =====
-- الكاتبان الشرعيان هما تريجرا المصروف والدفعة (SECURITY DEFINER بمالك postgres)،
-- ومفيش أي كاتب في الواجهة أو الـEdge (مقاس بالجرد).
DROP POLICY IF EXISTS zzz_no_direct_cash_tx_insert ON public.cash_transactions;
CREATE POLICY zzz_no_direct_cash_tx_insert ON public.cash_transactions
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (false);

-- ===== ٢.١ و٢.٢ اتنقلوا إلى 20261225236000 (ذرّيًا مع إزالة الكاتب اليدوي) =====

-- ===== ٣) expenses: الحالة ملك القاعدة، مش العميل =====
-- SECURITY INVOKER (الافتراضي) مقصود: عشان current_user يبقى المستدعي (authenticated)
-- مش مالك الدالة. لو الدالة SECURITY DEFINER، current_user بيبقى postgres والقيد مايشتغلش.
CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  -- الدوال SECURITY DEFINER بتشتغل بـpostgres، فالشرط ده مش بيلمسها
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.force_client_expense_pending() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.block_client_expense_status_change() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
CREATE TRIGGER trg_force_client_expense_pending
  BEFORE INSERT ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.force_client_expense_pending();

DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
CREATE TRIGGER trg_block_client_expense_status
  BEFORE UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.block_client_expense_status_change();

-- ===== ٤) _has_posted_journal بشركة صريحة =====
-- التوقيع القديم (text, uuid) بيتشال لأن وجوده مع نسخة ببارامتر افتراضي بيعمل غموض في النداء.
DROP FUNCTION IF EXISTS public._has_posted_journal(text, uuid);

CREATE OR REPLACE FUNCTION public._has_posted_journal(
  _source_type text,
  _source_id uuid,
  _tenant_id uuid DEFAULT NULL
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
      AND COALESCE(is_posted, false) = true
  );
$function$;

REVOKE ALL ON FUNCTION public._has_posted_journal(text,uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;

-- قفل الدفعة المرحّلة بقى بيمرّر شركة الدفعة نفسها، فمش معتمد على سياق الجلسة
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== ٥) ربط حارس الدفعة المرحّلة بالتريجر (مش تعريف دالة بس) =====
-- التريجر ده موجود في الريبو من ترحيل قديم، والحزمة كانت بتعيد تعريف الدالة من غير ما تتأكد
-- إن التريجر مربوط ومفعّل. الفحص ده بيثبت الربط، والـDO بيعمل التريجر لو مش موجود.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgrelid = 'public.payments'::regclass
       AND tgname = 'trg_prevent_posted_payment_mutation'
       AND NOT tgisinternal
  ) THEN
    CREATE TRIGGER trg_prevent_posted_payment_mutation
      BEFORE UPDATE OR DELETE ON public.payments
      FOR EACH ROW EXECUTE FUNCTION public.prevent_posted_payment_mutation();
  END IF;
END $$;

-- ===== ٦) تجميد كتابة النقدية طول النافذة (بين 234000 و236000) =====
-- السبب (مقاس): من بعد 233000 لحد نجاح 236000، الكاتب اليدوي القديم والتريجر ممكن يكتبوا
-- **حركتين** كاش لنفس الدفعة والرصيد يتزوّد مرتين. الحل المختار: منع حفظ أي دفعة/فاتورة
-- نقدية طول النافذة برسالة واضحة، لحد ما 236000 يخلص ويكمل ويشيل التجميد في نفس ترانساكشنها.
--
-- التجميد على `payments` لأن كل مسار كاش (حفظ فاتورة نقدية أو دفعة نقدية) بيدخل صف هنا.
-- غير النقدي مابيتأثرش.
CREATE OR REPLACE FUNCTION public.block_cash_writes_during_window()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO 'public'
AS $freeze$
BEGIN
  IF NEW.payment_method = 'cash'::public.payment_method THEN
    RAISE EXCEPTION 'CASH_WRITE_FREEZE: حفظ الفواتير والدفعات النقدية موقوف لحد ما 20261225236000 يكتمل'
      USING ERRCODE = 'check_violation',
            HINT = 'التجميد بيتشال أوتوماتيك في نهاية 20261225236000. غير النقدي شغال عادي.';
  END IF;
  RETURN NEW;
END;
$freeze$;

REVOKE ALL ON FUNCTION public.block_cash_writes_during_window() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS zz_cash_write_freeze ON public.payments;
CREATE TRIGGER zz_cash_write_freeze
  BEFORE INSERT ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.block_cash_writes_during_window();

COMMIT;
