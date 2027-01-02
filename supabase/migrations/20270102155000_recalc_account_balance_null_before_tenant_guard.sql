-- recalc_account_balance: الحساب الفاضي يرجع، مش يرمي NOT_FOUND.
--
-- الدالة كانت بتفحص ملكية الحساب قبل فحص الـNULL:
--
--   if auth.uid() is not null and not exists (
--     select 1 from chart_of_accounts t
--      where t.id = p_account_id and t.tenant_id = get_current_tenant()
--   ) then raise exception 'NOT_FOUND'; end if;
--   IF p_account_id IS NULL THEN RETURN; END IF;
--
-- وp_account_id = NULL معناها «مفيش صف مطابق»، فالحارس بيرمي NOT_FOUND قبل ما الدالة
-- توصل لسطر الـNULL اللي بيقول «مفيش حاجة تتقيس، ارجع».
--
-- مقيس 2027-01-02 على بناء من الميجريشنز: `select public.recalc_account_balance(null)`
-- من جلسة مستخدم حقيقي بيرمي NOT_FOUND. يعني أي سطر في journal_entries بحساب NULL —
-- أو DELETE على سطر OLD.account_id فاضي، والتريجر بينادي الدالة بالـOLD — بيوقف الكتابة
-- بخطأ بيقول «الحساب مش بتاعك» وهو مالوش علاقة بالملكية.
--
-- الإصلاح: الفحص الفاضي بيتنقل فوق الحارس، والفحص المكرر اللي بعده بيتشال. باقي الجسم
-- زي ما هو حرفيًا. سلوك الحارس على حساب حقيقي ما اتغيرش: حساب مش بتاع الشركة لسه بيرمي
-- NOT_FOUND (مقيس بعد التغيير).
create or replace function public.recalc_account_balance(p_account_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  v_normal text;
  v_debit numeric;
  v_credit numeric;
  v_balance numeric;
BEGIN
  -- Nothing to recalculate. Checked before the tenant guard: the guard asks whether this
  -- account belongs to the caller's company, and a NULL id belongs to nobody, so it would
  -- answer NOT_FOUND to a question nobody asked.
  IF p_account_id IS NULL THEN RETURN; END IF;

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
END;
$function$;
