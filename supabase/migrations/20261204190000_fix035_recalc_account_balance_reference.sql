-- FIX-035 — recalc_account_balance.
--
-- The function was dead: its tenant guard read public.accounts, a table that does not
-- exist (the real one is chart_of_accounts), so every call raised
--   ERROR: relation "public.accounts" does not exist
-- before doing anything. Nothing calls it today (no trigger, no app call site; the only
-- copy lives in supabase/repairs/fix_account_balances.sql), which is why nobody noticed.
--
-- This migration changes one identifier and nothing else: the guard now reads the same
-- table the body already reads and writes. The logic was read end to end and matches the
-- name: it takes the account's normal_balance, sums posted journal lines only
-- (journals.is_posted = true), orients the result by debit/credit, and writes
-- chart_of_accounts.current_balance only when it differs.
--
-- It is NOT run here. On the test tenant the stored balances do not equal the posted-line
-- sums for every account (e.g. 1120 stored 200000 / computed 100000, 1130 stored 52100 /
-- computed 46700), so executing it would move real balances. That divergence is reported
-- separately instead of being "fixed" by a recalculation nobody asked for.

CREATE OR REPLACE FUNCTION public.recalc_account_balance(p_account_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_normal text;
  v_debit numeric;
  v_credit numeric;
  v_balance numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.chart_of_accounts t
     where t.id = p_account_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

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
$function$;
