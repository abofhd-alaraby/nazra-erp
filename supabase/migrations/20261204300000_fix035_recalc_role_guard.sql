-- FIX-035: a direct RPC call to recalc_account_balance needs accounting/edit. The journal triggers that call it
-- run at trigger depth >= 1 and are unaffected (a sales user posting an invoice still updates balances).
-- Service-role/migration callers (auth.uid() is null) are unaffected. Grants unchanged.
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
