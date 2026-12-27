-- SECURITY DEFINER sweep (141 functions executable by `authenticated`, reviewed one by one).
-- Holes closed here, each measured as a signed-in user before and after:
--  1 claim_pending_events        any user could claim and read every company's queued events.
--  2 purge_old_audit_records     any user could delete every company's audit trail older than 180 days.
--  3 post_document_atomic        trusted tenant_id from the caller's own JSON (cross-company posting).
--  4 find_duplicate_customers    NULL tenant returned customers of ALL companies.
--  5 validate_ledger_integrity   caller-chosen tenant, NULL = all companies' journal ids.
--  6 reverse_stock_for_credit_note  no tenant filter, no permission check, adds stock.
--  7 maintenance / internal helpers with no browser caller (list below) -> service_role only.
-- Callers checked first: edge functions use the service-role client; DB-internal callers are
-- SECURITY DEFINER functions or triggers that run as the owner, so they keep working.

-- find_duplicate_customers calls extensions.similarity(); pg_trgm was missing on this project, so the
-- duplicate-customers screen failed for everyone (preexisting, not caused by the sweep).
-- pg_trgm is the platform's; find_duplicate_customers calls extensions.similarity() at run time, not
-- while the schema is created. Enable it when present and keep the sweep running when it is not.
DO $trgm$
BEGIN
  CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_trgm unavailable here (%): the duplicate-customers screen stays unavailable', SQLERRM;
END
$trgm$;

CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_cc uuid; v_pr uuid; v_dp uuid;
BEGIN
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      v_side := lower(v_line->>'side');
      v_amount := round(COALESCE((v_line->>'amount')::numeric, 0), 2);
      IF v_amount <= 0 THEN CONTINUE; END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
    RAISE;
  END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.validate_ledger_integrity(_tenant_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(check_name text, status text, failing_count bigint, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE _t uuid := CASE WHEN auth.uid() IS NOT NULL THEN public.get_current_tenant()
                        ELSE COALESCE(_tenant_id, public.get_current_tenant()) END;
BEGIN
  RETURN QUERY
  WITH agg AS (
    SELECT j.id AS journal_id,
           ROUND(SUM(je.debit_amount)::numeric, 2)  AS d,
           ROUND(SUM(je.credit_amount)::numeric, 2) AS c
    FROM public.journals j
    JOIN public.journal_entries je ON je.journal_id = j.id
    WHERE (_t IS NULL OR j.tenant_id = _t)
    GROUP BY j.id
  ), unbalanced AS (SELECT journal_id, d, c FROM agg WHERE d <> c)
  SELECT 'debit_equals_credit'::text,
         CASE WHEN COUNT(*) = 0 THEN 'pass' ELSE 'fail' END,
         COUNT(*),
         COALESCE(jsonb_agg(jsonb_build_object('journal_id', journal_id, 'debit', d, 'credit', c)) FILTER (WHERE journal_id IS NOT NULL), '[]'::jsonb)
  FROM unbalanced;

  RETURN QUERY
  SELECT 'no_orphan_lines'::text,
         CASE WHEN COUNT(*) = 0 THEN 'pass' ELSE 'fail' END,
         COUNT(*),
         COALESCE(jsonb_agg(jsonb_build_object('line_id', je.id)) FILTER (WHERE je.id IS NOT NULL), '[]'::jsonb)
  FROM public.journal_entries je
  LEFT JOIN public.journals j ON j.id = je.journal_id
  WHERE j.id IS NULL AND (_t IS NULL OR je.tenant_id = _t);

  RETURN QUERY
  SELECT 'posted_journals_have_lines'::text,
         CASE WHEN COUNT(*) = 0 THEN 'pass' ELSE 'fail' END,
         COUNT(*),
         COALESCE(jsonb_agg(jsonb_build_object('journal_id', j.id)) FILTER (WHERE j.id IS NOT NULL), '[]'::jsonb)
  FROM public.journals j
  WHERE j.is_posted = true
    AND (_t IS NULL OR j.tenant_id = _t)
    AND NOT EXISTS (SELECT 1 FROM public.journal_entries je WHERE je.journal_id = j.id);

  RETURN QUERY
  WITH agg AS (
    SELECT j.id, j.total_debit, j.total_credit,
           ROUND(SUM(je.debit_amount)::numeric, 2)  AS sd,
           ROUND(SUM(je.credit_amount)::numeric, 2) AS sc
    FROM public.journals j
    JOIN public.journal_entries je ON je.journal_id = j.id
    WHERE (_t IS NULL OR j.tenant_id = _t)
    GROUP BY j.id
  ), mismatched AS (
    SELECT id FROM agg
    WHERE ROUND(total_debit::numeric, 2) <> sd OR ROUND(total_credit::numeric, 2) <> sc
  )
  SELECT 'stored_totals_match_lines'::text,
         CASE WHEN COUNT(*) = 0 THEN 'pass' ELSE 'fail' END,
         COUNT(*),
         COALESCE(jsonb_agg(jsonb_build_object('journal_id', id)) FILTER (WHERE id IS NOT NULL), '[]'::jsonb)
  FROM mismatched;
END;
$function$;

create or replace function public.find_duplicate_customers(p_tenant_id uuid default null)
 returns table(id1 uuid, name1 text, phone1 text, id2 uuid, name2 text, phone2 text, similarity_score double precision, match_type text)
 language plpgsql stable security definer set search_path to 'public'
as $f$
declare _t uuid;
begin
  if auth.uid() is not null then
    _t := public.get_current_tenant();
    if _t is null or not public.check_section_permission(auth.uid(),'customers','view') then
      raise exception 'PERMISSION_DENIED' using errcode='42501';
    end if;
  else
    _t := p_tenant_id;
  end if;
  return query
  select * from (
    select a.id as id1, a.name as name1, a.phone as phone1, b.id as id2, b.name as name2, b.phone as phone2,
           extensions.similarity(a.name, b.name)::float as sim, 'name'::text as mtype
    from customers a join customers b on a.id < b.id
    where (_t is null or (a.tenant_id = _t and b.tenant_id = _t))
      and extensions.similarity(a.name, b.name) > 0.5
    union all
    select a.id, a.name, a.phone, b.id, b.name, b.phone, 1.0::float, 'phone'::text
    from customers a join customers b on a.id < b.id
    where (_t is null or (a.tenant_id = _t and b.tenant_id = _t))
      and a.phone is not null and a.phone != '' and a.phone = b.phone
      and extensions.similarity(a.name, b.name) <= 0.5
  ) sub order by sub.sim desc limit 50;
end;
$f$;

revoke execute on function public.claim_pending_events(integer) from public, anon, authenticated;
grant execute on function public.claim_pending_events(integer) to service_role;
revoke execute on function public.record_event_metric(text, boolean, numeric) from public, anon, authenticated;
grant execute on function public.record_event_metric(text, boolean, numeric) to service_role;
revoke execute on function public.record_dispatcher_batch(text, integer, integer, integer, integer, integer, integer, text, timestamp with time zone) from public, anon, authenticated;
grant execute on function public.record_dispatcher_batch(text, integer, integer, integer, integer, integer, integer, text, timestamp with time zone) to service_role;
revoke execute on function public.record_dispatcher_event_execution(text, uuid, text, text, uuid, uuid, text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.record_dispatcher_event_execution(text, uuid, text, text, uuid, uuid, text, text, integer, integer) to service_role;
revoke execute on function public.purge_old_audit_records() from public, anon, authenticated;
grant execute on function public.purge_old_audit_records() to service_role;
revoke execute on function public.prune_expired_idempotency() from public, anon, authenticated;
grant execute on function public.prune_expired_idempotency() to service_role;
revoke execute on function public.refresh_enterprise_mvs() from public, anon, authenticated;
grant execute on function public.refresh_enterprise_mvs() to service_role;
revoke execute on function public.refresh_customer_stats_mv() from public, anon, authenticated;
grant execute on function public.refresh_customer_stats_mv() to service_role;
revoke execute on function public.refresh_mv_dashboard_counts() from public, anon, authenticated;
grant execute on function public.refresh_mv_dashboard_counts() to service_role;
revoke execute on function public.reverse_stock_for_credit_note(uuid) from public, anon, authenticated;
grant execute on function public.reverse_stock_for_credit_note(uuid) to service_role;
revoke execute on function public.log_posting_failure(uuid, text, uuid, text, text) from public, anon, authenticated;
grant execute on function public.log_posting_failure(uuid, text, uuid, text, text) to service_role;
revoke execute on function public.resolve_posting_account(uuid, text) from public, anon, authenticated;
grant execute on function public.resolve_posting_account(uuid, text) to service_role;
revoke execute on function public.emit_event(text, text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.emit_event(text, text, uuid, jsonb) to service_role;
