-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: c26ea2380773f8e5b0970fb119521ae0d4c36cc48d2c826fc46bdfce75179746

-- ============================================================================
-- H17 — باقي سلسلة مسار الدفع: اللي create_payment_posted بيعتمد عليه
-- الجرد (٢٨ ديسمبر): ٢٤ دالة و١٢ تريجر في الكتالوج الحيّ ومفيش أي ترحيل بيعملهم.
-- حزمة H10 ضافت create_payment_posted و_payment_row_and_journal، ودول لوحدهم مش كفاية:
--   · الدفعة النقدية بتفشل، لأن create_payment_posted بينادي _assert_cash_register.
--   · أي دفعة على عميل مختلف عن عميل الفاتورة مابتترفضش، لأن التريجر مش موجود.
--   · الدفعة النقدية مابتسجّلش حركة خزنة، لأن التريجر مش موجود.
--   · ولو التريجر اتضاف لوحده، الـON CONFLICT بتاعه بيفشل لأن الفهرس الفريد مش موجود
--     (اتأكدت: الترحيلات فيها فهرس المصاريف ux_cash_transactions_expense_reference،
--      وفهرس الدفعات uq_cash_tx_payment_ref موجود في الحيّ بس).
--
-- المصدر: لقطة الكتالوج الحيّ 20261218000000_baseline_from_live.sql، والأجسام منقولة حرفيًا.
-- فرق واحد مقصود عن الحيّ: search_path بقى 'public', 'pg_temp' (الجسم ما اتلمسش).
--
-- بصمات الأجسام — للمقارنة مع الحيّ، وللتحقق اللي بيفشل الترحيل:
--   _assert_cash_register                    sha256 83f5f4d8e05ec1770d3b0b63d11dcc897fbfc91a9857dda07815f7e180350f66
--                                            md5    02c0cfbc3344931326ada1a678f92010
--   guard_payment_customer_matches_invoice   sha256 b6900760af6b5609d25fe02e92ad2f986428a05cef19a1f37d262f7d4e926fdb
--                                            md5    b1b134b5174f334e5835f56589e9deef
--   sync_payment_cash_movement               sha256 070c7a8a5c9275d428877695385ecd976db477cead76660f6e5abe1a2854ffae
--                                            md5    53c4917d818f238b21303add34a27d71
-- التحقق بيقارن md5 لأنه مدمج في بوستجرس ومش محتاج pgcrypto (مكانها غير مضمون).
-- البصمة محسوبة على prosrc كما يُخزَّن بالحرف: من أول سطر بعد $function$ لآخر سطر قبله،
-- شاملًا سطر البدء وسطر الانتهاء. الحساب على نص pg_get_functiondef من غيرهم كان غلط،
-- وأول تشغيل للهارنس مسكه: البصمة القديمة كانت محسوبة على الجسم بعد شيل السطرين.
--
-- مش جواه settle_invoices_atomic بالقصد: عليه حزمة قفل عند وكيل تاني، ولازم نسخة واحدة.
-- لا يغيّر رقم مالي ولا يحذف صفوفًا. على المنشورة: كل دي موجودة بالفعل، فالترحيل لا يغيّر شيئًا.
-- ============================================================================
-- حد التسليم بالنص: **الأجسام منقولة من السيرفر ومتحققة بالبصمة. بلوكات التحقق (VERIFY) والتراجع
-- مكتوبة ومش متشغّلة. الحزمة بلا قياس، ومحتاجة هارنس.**
-- وأخطر من كده: بلوك VERIFY نفسه مش متشغّل، فممكن يفشل في الصياغة وقت التطبيق ويوقف الترحيل.
-- حزمة فيها بلوك تحقق مش متشغّل مش أقوى من حزمة مفيهوش — هي أسوأ، لأنها بتدّي شكل المتحقَّق.

DO $$ BEGIN
  RAISE NOTICE 'H17 execute | db=% | user=%', current_database(), current_user;
END $$;

-- ---------------------------------------------------------------------------
-- 1) الفهرس الفريد اللي ON CONFLICT بيعتمد عليه (حركة خزنة واحدة لكل دفعة)
-- ---------------------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS uq_cash_tx_payment_ref ON public.cash_transactions USING btree (reference_type, reference_id) WHERE (reference_type = 'payment'::text);

-- ---------------------------------------------------------------------------
-- 2) _assert_cash_register — الصندوق موجود، من نفس الشركة، ومفتوح
-- ---------------------------------------------------------------------------
-- public._assert_cash_register(p_tenant uuid, p_register uuid)
CREATE OR REPLACE FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_reg record;
BEGIN
  SELECT r.id, r.tenant_id, r.is_active INTO v_reg
    FROM public.cash_registers r WHERE r.id = p_register;

  IF v_reg.id IS NULL THEN
    RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
  END IF;
  IF v_reg.tenant_id IS DISTINCT FROM p_tenant THEN
    RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
  END IF;
  IF NOT v_reg.is_active THEN
    RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول — افتحه أو اختار صندوق تاني'
      USING ERRCODE = 'check_violation';
  END IF;
END;
$function$;
revoke all on function public._assert_cash_register(p_tenant uuid, p_register uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3) guard_payment_customer_matches_invoice — دفعة على عميل غير عميل الفاتورة تترفض
-- ---------------------------------------------------------------------------
-- public.guard_payment_customer_matches_invoice()
CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.guard_payment_customer_matches_invoice() from public, anon, authenticated, service_role;
grant execute on function public.guard_payment_customer_matches_invoice() to service_role;

-- ---------------------------------------------------------------------------
-- 4) sync_payment_cash_movement — الدفعة النقدية تعمل حركة خزنة، والحذف يشيلها
-- ---------------------------------------------------------------------------
-- public.sync_payment_cash_movement()
CREATE OR REPLACE FUNCTION public.sync_payment_cash_movement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_reg record;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- حركة للنقدي بس: أي طريقة دفع تانية مالهاش أثر على الخزنة حتى لو الحقل اتملى
    IF NEW.payment_method <> 'cash'::public.payment_method OR NEW.cash_register_id IS NULL THEN
      RETURN NULL;
    END IF;

    SELECT r.id, r.tenant_id, r.is_active INTO v_reg
      FROM public.cash_registers r WHERE r.id = NEW.cash_register_id FOR UPDATE;

    IF v_reg.id IS NULL THEN
      RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
    END IF;
    IF v_reg.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
    END IF;
    IF NOT v_reg.is_active THEN
      RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول' USING ERRCODE = 'check_violation';
    END IF;

    -- القيد الفريد هو الحارس النهائي: أي كتابة تانية لنفس الدفعة بتترمي، مهما كان مصدرها
    INSERT INTO public.cash_transactions (
      tenant_id, register_id, transaction_type, amount, balance_after,
      reference_type, reference_id, description, created_by
    ) VALUES (
      NEW.tenant_id, NEW.cash_register_id, 'income', NEW.amount, 0,
      'payment', NEW.id,
      'تحصيل: ' || COALESCE(NEW.payment_number, NEW.id::text), NEW.created_by
    )
    ON CONFLICT (reference_type, reference_id) WHERE reference_type = 'payment' DO NOTHING;

    RETURN NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.cash_transactions t
     WHERE t.reference_type = 'payment' AND t.reference_id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN NULL;
END;
$function$;
revoke all on function public.sync_payment_cash_movement() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5) التريجران
-- ---------------------------------------------------------------------------
drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
CREATE TRIGGER trg_guard_payment_customer_matches_invoice
  BEFORE INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.guard_payment_customer_matches_invoice();

drop trigger if exists trg_sync_payment_cash_movement on public.payments;
CREATE TRIGGER trg_sync_payment_cash_movement
  AFTER INSERT OR DELETE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.sync_payment_cash_movement();

-- ---------------------------------------------------------------------------
-- 6) المنح زي الحيّ بالظبط
-- ---------------------------------------------------------------------------
grant EXECUTE on function public._assert_cash_register(p_tenant uuid, p_register uuid) to postgres;
grant EXECUTE on function public.guard_payment_customer_matches_invoice() to postgres;
grant EXECUTE on function public.guard_payment_customer_matches_invoice() to service_role;
grant EXECUTE on function public.sync_payment_cash_movement() to postgres;

-- ---------------------------------------------------------------------------
-- 7) تحقق: موجودين، SECURITY DEFINER، الجسم زي المسجّل، التريجران متفعّلين، الفهرس موجود
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_row oid;
  v_pay oid;
  v_bad text := '';
  v_src text;
BEGIN
  SELECT p.oid INTO v_row FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = '_assert_cash_register'
     AND pg_get_function_identity_arguments(p.oid) = 'p_tenant uuid, p_register uuid';
  IF v_row IS NULL THEN v_bad := v_bad || ' _assert_cash_register'; END IF;

  SELECT p.oid INTO v_pay FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'guard_payment_customer_matches_invoice'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_pay IS NULL THEN v_bad := v_bad || ' guard_payment_customer_matches_invoice'; END IF;

  SELECT p.oid INTO v_pay FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'sync_payment_cash_movement'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_pay IS NULL THEN v_bad := v_bad || ' sync_payment_cash_movement'; END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'H17 VERIFY FAILED: دوال مش موجودة أو توقيع مختلف:%', v_bad;
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname IN ('_assert_cash_register','guard_payment_customer_matches_invoice','sync_payment_cash_movement')
       AND NOT p.prosecdef
  ) THEN
    RAISE EXCEPTION 'H17 VERIFY FAILED: كل الدوال لازم تكون SECURITY DEFINER';
  END IF;

  -- الأجسام زي المسجّل (نفس فكرة H10: شرط بيفشل، مش رقم بيتطبع)
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = '_assert_cash_register';
  IF md5(v_src) <> '02c0cfbc3344931326ada1a678f92010' THEN
    RAISE EXCEPTION 'BODY CHANGED: _assert_cash_register — expected % got %', '02c0cfbc3344931326ada1a678f92010', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'guard_payment_customer_matches_invoice';
  IF md5(v_src) <> 'b1b134b5174f334e5835f56589e9deef' THEN
    RAISE EXCEPTION 'BODY CHANGED: guard_payment_customer_matches_invoice — expected % got %', 'b1b134b5174f334e5835f56589e9deef', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'sync_payment_cash_movement';
  IF md5(v_src) <> '53c4917d818f238b21303add34a27d71' THEN
    RAISE EXCEPTION 'BODY CHANGED: sync_payment_cash_movement — expected % got %', '53c4917d818f238b21303add34a27d71', md5(v_src);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_guard_payment_customer_matches_invoice' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H17 VERIFY FAILED: trg_guard_payment_customer_matches_invoice مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_sync_payment_cash_movement' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H17 VERIFY FAILED: trg_sync_payment_cash_movement مش موجود';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'public' AND indexname = 'uq_cash_tx_payment_ref') THEN
    RAISE EXCEPTION 'H17 VERIFY FAILED: uq_cash_tx_payment_ref مش موجود — ON CONFLICT بتاع حركة الخزنة هيفشل';
  END IF;

  RAISE NOTICE 'H17 VERIFY | 3 دوال + 2 تريجر + فهرس | bodies match the header fingerprint (md5)';
END $$;
