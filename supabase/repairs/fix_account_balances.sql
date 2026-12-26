-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: غير قابل للقياس محليًا
-- not measurable locally - it backfills chart_of_accounts.current_balance from journals, and a clean build has no journals
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
-- Account balances by account nature:
--   debit-normal  (asset, expense)   -> balance = debits - credits
--   credit-normal (liability, equity, revenue) -> balance = credits - debits
CREATE OR REPLACE FUNCTION public.recalc_account_balance(p_account_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  v_normal text;
  v_debit numeric;
  v_credit numeric;
  v_balance numeric;
BEGIN
  IF p_account_id IS NULL THEN RETURN; END IF;

  SELECT normal_balance::text INTO v_normal
  FROM public.chart_of_accounts WHERE id = p_account_id;
  IF v_normal IS NULL THEN RETURN; END IF;

  SELECT COALESCE(SUM(e.debit_amount), 0), COALESCE(SUM(e.credit_amount), 0)
    INTO v_debit, v_credit
  FROM public.journal_entries e
  JOIN public.journals j ON j.id = e.journal_id
  WHERE e.account_id = p_account_id
    AND j.is_posted = true;

  IF lower(v_normal) = 'credit' THEN
    v_balance := v_credit - v_debit;
  ELSE
    v_balance := v_debit - v_credit;
  END IF;

  UPDATE public.chart_of_accounts
     SET current_balance = v_balance,
         updated_at = now()
   WHERE id = p_account_id
     AND current_balance IS DISTINCT FROM v_balance;
END
$fn$;

CREATE OR REPLACE FUNCTION public.trg_journal_entries_balance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    PERFORM public.recalc_account_balance(OLD.account_id);
  END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN
    PERFORM public.recalc_account_balance(NEW.account_id);
  END IF;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.trg_journal_posted_balance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE r record;
BEGIN
  IF NEW.is_posted IS DISTINCT FROM OLD.is_posted THEN
    FOR r IN SELECT DISTINCT account_id FROM public.journal_entries WHERE journal_id = NEW.id LOOP
      PERFORM public.recalc_account_balance(r.account_id);
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

DROP TRIGGER IF EXISTS trg_journal_entries_balance ON public.journal_entries;
CREATE TRIGGER trg_journal_entries_balance
AFTER INSERT OR UPDATE OR DELETE ON public.journal_entries
FOR EACH ROW EXECUTE FUNCTION public.trg_journal_entries_balance();

DROP TRIGGER IF EXISTS trg_journal_posted_balance ON public.journals;
CREATE TRIGGER trg_journal_posted_balance
AFTER UPDATE OF is_posted ON public.journals
FOR EACH ROW EXECUTE FUNCTION public.trg_journal_posted_balance();

-- backfill
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT id FROM public.chart_of_accounts LOOP
    PERFORM public.recalc_account_balance(r.id);
  END LOOP;
END $$;
