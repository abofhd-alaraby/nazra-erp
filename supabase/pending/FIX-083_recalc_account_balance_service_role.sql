-- FIX-083 (APPLIED 2026-12-04 13:58:11 Cairo; file content as of commit dca88b76; the file is kept in pending/ only as the record): recalc_account_balance rejects every service_role call.
--
-- History (git + live definition):
--   bdf5273a 06:47  20261204085000_definer_tenant_filters.sql added a tenant guard that read public.accounts
--                   (table does not exist) -> the function failed for every caller, including the journal triggers.
--   157d0b69 11:34  20261204190000: guard now reads chart_of_accounts, still compares to get_current_tenant().
--   a45d8cab 12:17  20261204300000: added the accounting/edit check for direct calls (triggers unaffected).
-- get_current_tenant() is NULL when auth.uid() is NULL (service_role, which is what the edge functions use
-- to post journals), so 'tenant_id = get_current_tenant()' is never true and the guard raises NOT_FOUND.
-- Measured 2026-12-04 13:53 (Cairo), ROLLBACK: service_role post_document_atomic -> NOT_FOUND from
-- recalc_account_balance line 18, with and without FIX-082.
-- Auto-posting in approve-invoice / process-payment / approve-expense swallows that error ("non-fatal").
--
-- Change: the tenant check applies only when auth.uid() IS NOT NULL. Nothing else changes (same signature,
-- same owner, same grants, same accounting/edit check). Cross-tenant users are still refused.
-- Not in the frozen guard family.
--
-- TEMPORARY WORKAROUND (stated explicitly, per partner request 13:57):
--   the 'auth.uid() IS NOT NULL' condition skips the tenant check for every caller that has no user
--   (service_role, cron, migrations). It is not the permanent design. The permanent version derives the
--   tenant from the account row itself (or takes it as an argument) instead of get_current_tenant(), and
--   belongs in the redesign batch together with the other posting-path functions that call
--   get_current_tenant(): create_journal_reversal, record_supplier_payment, emit_event (via
--   emit_payment_received), set_tenant_id_default, track_changes, and public._has_posted_journal (frozen
--   family; only reported, not edited).
--   Correction to the 190000 header: it said nothing calls this function. Live catalog: two triggers do,
--   trg_journal_entries_balance (journal_entries) and trg_journal_posted_balance (journals).
--
-- Rollback: re-run the previous definition from supabase/migrations/20261204300000_fix035_recalc_role_guard.sql.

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
