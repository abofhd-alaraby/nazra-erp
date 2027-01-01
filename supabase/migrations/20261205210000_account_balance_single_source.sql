-- chart_of_accounts.current_balance: the database is the only writer.
-- The balance is already computed in the database: recalc_account_balance runs from the AFTER triggers
-- trg_journal_entries_balance (journal_entries) and trg_journal_posted_balance (journals.is_posted).
-- Formula (unchanged): normal side of the account over entries of posted journals.
-- This change fixes two real gaps:
--  1. recalc_account_balance did not lock the account row. Two postings on the same account at the same
--     time could each sum without the other, and the later UPDATE wrote a stale total over the earlier one.
--     It now locks the account row FOR UPDATE before it sums (live body kept, one SELECT changed).
--  2. Any client could write current_balance directly (coaRepository.upsertAccount sent it). The new guard
--     ignores a write that does not come from recalc_account_balance. A new account starts at 0.
-- There is no opening_balance column on purpose: an opening balance is posted as an opening journal.
-- Backfill check on the 29 live accounts: no journals, no entries, every stored balance is 0, every difference is 0.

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
  -- direct calls (not from a trigger) need accounting/edit
  IF pg_trigger_depth() = 0 AND auth.uid() IS NOT NULL
     AND NOT public.check_section_permission(auth.uid(), 'accounting', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  -- tenant guard: the record must belong to the caller's company
  -- Signed-in callers: the account must belong to their company.
  -- auth.uid() IS NULL means service_role / cron / migration (trusted server contexts, no tenant context):
  -- there get_current_tenant() is NULL by design, so the check would reject every legitimate posting.
  if auth.uid() is not null and not exists (
    select 1 from public.chart_of_accounts t
     where t.id = p_account_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  IF p_account_id IS NULL THEN RETURN; END IF;

  -- lock the account first: a concurrent posting waits here, then sums with a fresh snapshot,
  -- so its total includes the other posting and a stale total is never written back
  SELECT normal_balance::text INTO v_normal
  FROM public.chart_of_accounts WHERE id = p_account_id FOR UPDATE;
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

  PERFORM set_config('app.balance_writer', '1', true);
  UPDATE public.chart_of_accounts
     SET current_balance = v_balance,
         updated_at = now()
   WHERE id = p_account_id
     AND current_balance IS DISTINCT FROM v_balance;
  PERFORM set_config('app.balance_writer', '', true);
END
$function$;

CREATE OR REPLACE FUNCTION public.trg_journal_posted_balance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r record;
BEGIN
  IF NEW.is_posted IS DISTINCT FROM OLD.is_posted THEN
    FOR r IN SELECT DISTINCT account_id FROM public.journal_entries WHERE journal_id = NEW.id ORDER BY account_id LOOP
      PERFORM public.recalc_account_balance(r.account_id);
    END LOOP;
  END IF;
  RETURN NULL;
END
$function$;

CREATE OR REPLACE FUNCTION public.guard_account_balance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
BEGIN
  IF TG_OP = 'INSERT' THEN NEW.current_balance := 0; RETURN NEW; END IF;
  IF NEW.current_balance IS DISTINCT FROM OLD.current_balance
     AND COALESCE(current_setting('app.balance_writer', true), '') <> '1' THEN
    NEW.current_balance := OLD.current_balance;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.guard_account_balance() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zzz_guard_account_balance BEFORE INSERT OR UPDATE ON public.chart_of_accounts FOR EACH ROW EXECUTE FUNCTION public.guard_account_balance();

