-- 20261225234000_db_layer_guards.rollback.sql
--
-- رجوع كامل: بيمسح السياسات والتريجرات والدوال اللي اتضافت، وبيرجّع
-- `_has_posted_journal` للتوقيع القديم (text, uuid) وقفل الدفعة المرحّلة لنسخته اللي
-- كانت بتعتمد على سياق الجلسة.
--
-- تحذير: بعد الرجوع، الإدخال المباشر على payments وcash_transactions بيرجع مسموح،
-- وتغيير حالة المصروف من العميل بيرجع ممكن — وده بالظبط اللي الملف ده بيقفله.

BEGIN;

DROP POLICY IF EXISTS zzz_no_direct_payment_insert ON public.payments;
DROP POLICY IF EXISTS zzz_no_direct_cash_tx_insert ON public.cash_transactions;

DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
REVOKE ALL ON FUNCTION public.force_client_expense_pending() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.block_client_expense_status_change() FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.force_client_expense_pending();
DROP FUNCTION IF EXISTS public.block_client_expense_status_change();

DROP FUNCTION IF EXISTS public._has_posted_journal(text, uuid, uuid);
CREATE OR REPLACE FUNCTION public._has_posted_journal(_source_type text, _source_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = public.get_current_tenant()
      AND COALESCE(is_posted, false) = true
  );
$function$;
REVOKE ALL ON FUNCTION public._has_posted_journal(text,uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id) THEN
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

COMMIT;
