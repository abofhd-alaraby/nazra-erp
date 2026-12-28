-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 374cfd91e74f215281fbeff235a3710d8ea077437dcc0d86842442c8ed786140

-- =====================================================================
-- Nazra ERP - pkg-search-path-harden
-- تحصين search_path على ٢٠ دالة definer ممنوحة للعميل فيها مراجع جدول بلا تأهيل
-- =====================================================================
-- Why this is THE fix, not a nicety: PostgreSQL searches pg_temp FIRST for
-- relations when it is not named in search_path. Naming it LAST in an explicit
-- path makes it searched last, so public.invoices resolves before any
-- session-local pg_temp.invoices. Zero change to any function body.
--
-- Measured surface: 20 functions, definer + EXECUTE to authenticated, at least
-- one unqualified table reference, search_path without pg_temp; TEMP on the
-- database is granted to authenticated. Check: checks-search-path-hijack-surface.sql
--
-- Fingerprints: prosrc does NOT change. The signature hash (sig) DOES, because
-- proconfig is part of it — expected, and stated in the delivery. The post-check
-- proves prosrc is byte-identical for all 20.
--
-- The runner owns the transaction: no BEGIN/COMMIT here.
-- =====================================================================
\set ON_ERROR_STOP on
SELECT pg_advisory_xact_lock(hashtext('nazra-pkg-search-path-harden'));

DO $S_APPLY$
DECLARE
  i int; v_fn text; v_cfg text; v_sig text; v_oid oid; v_snap text; v_done int := 0;
  v_expected text[] := ARRAY[
    'check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid)',
    'compute_permission_matrix(_user_id uuid)',
    'find_duplicate_customers(p_tenant_id uuid)',
    'get_approval_chain(_entity_type text, _amount numeric)',
    'get_customer_aging(_customer_id uuid)',
    'get_customer_chart_data(_customer_id uuid)',
    'get_customer_financial_summary(_customer_id uuid)',
    'get_customer_health_score(_customer_id uuid)',
    'get_dashboard_overview()',
    'get_permission_matrix(_user_id uuid)',
    'get_sidebar_counts()',
    'get_supplier_aging(_supplier_id uuid)',
    'get_supplier_chart_data(_supplier_id uuid)',
    'get_supplier_financial_summary(_supplier_id uuid)',
    'get_supplier_health_score(_supplier_id uuid)',
    'get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date)',
    'log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb)',
    'log_slow_query(_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb)',
    'needs_approval(_entity_type text, _amount numeric)',
    'nz_post_credit_note_inventory(_credit_note_id uuid)'
  ];
BEGIN
  FOR i IN 1 .. array_length(v_expected,1) LOOP
    v_fn := v_expected[i];
    SELECT p.oid, coalesce(array_to_string(p.proconfig,';'),'(none)')
      INTO v_oid, v_cfg
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_oid IS NULL THEN RAISE EXCEPTION 'PREREQUISITE_MISSING: public.%', v_fn; END IF;
    IF v_cfg <> 'search_path=public' THEN
      RAISE EXCEPTION 'BASELINE_MISMATCH: % search_path=% (المتوقع public فقط)', v_fn, v_cfg;
    END IF;
  END LOOP;

  SELECT json_agg(json_build_object('f', p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
                                    'r', encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')))::text
    INTO v_snap FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public';
  PERFORM set_config('nz.s_snap', v_snap, false);

  FOR i IN 1 .. array_length(v_expected,1) LOOP
    v_fn := v_expected[i];
    SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    EXECUTE format('ALTER FUNCTION %s SET search_path TO %L, %L', v_oid::regprocedure, 'public', 'pg_temp');
    v_done := v_done + 1;
  END LOOP;
  RAISE NOTICE 'S_APPLY_OK: % من 20 اتحصّنوا', v_done;
END
$S_APPLY$;

DO $S_POST$
DECLARE
  i int; v_fn text; v_cfg text; v_changed int; v_bad text[] := '{}';
  v_expected text[] := ARRAY[
    'check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid)',
    'compute_permission_matrix(_user_id uuid)',
    'find_duplicate_customers(p_tenant_id uuid)',
    'get_approval_chain(_entity_type text, _amount numeric)',
    'get_customer_aging(_customer_id uuid)',
    'get_customer_chart_data(_customer_id uuid)',
    'get_customer_financial_summary(_customer_id uuid)',
    'get_customer_health_score(_customer_id uuid)',
    'get_dashboard_overview()',
    'get_permission_matrix(_user_id uuid)',
    'get_sidebar_counts()',
    'get_supplier_aging(_supplier_id uuid)',
    'get_supplier_chart_data(_supplier_id uuid)',
    'get_supplier_financial_summary(_supplier_id uuid)',
    'get_supplier_health_score(_supplier_id uuid)',
    'get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date)',
    'log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb)',
    'log_slow_query(_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb)',
    'needs_approval(_entity_type text, _amount numeric)',
    'nz_post_credit_note_inventory(_credit_note_id uuid)'
  ];
BEGIN
  FOR i IN 1 .. array_length(v_expected,1) LOOP
    v_fn := v_expected[i];
    SELECT coalesce(array_to_string(p.proconfig,';'),'(none)') INTO v_cfg
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_cfg <> 'search_path=public, pg_temp' THEN v_bad := v_bad || (v_fn||'='||v_cfg); END IF;
  END LOOP;
  IF array_length(v_bad,1) > 0 THEN RAISE EXCEPTION 'SEARCH_PATH_NOT_SET: %', array_to_string(v_bad,' · '); END IF;

  SELECT count(*) INTO v_changed
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    JOIN jsonb_array_elements(current_setting('nz.s_snap')::jsonb) s
      ON s->>'f' = p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'
   WHERE n.nspname='public' AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') <> s->>'r';
  IF v_changed <> 0 THEN RAISE EXCEPTION 'BODY_CHANGED: % دالة تغيّر جسمها — المتوقع صفر', v_changed; END IF;
  RAISE NOTICE 'S_POST_OK: 20 دالة search_path = public, pg_temp · صفر تغيير في الأجسام';
END
$S_POST$;
