-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 743a38b5c2fe27297b6e008449f9b1ed1ec5f04edfa811797622bc285ea132ab

-- =====================================================================
-- pkg-search-path-harden - rollback (self-contained, no BEGIN/COMMIT)
-- =====================================================================
\set ON_ERROR_STOP on
SELECT pg_advisory_xact_lock(hashtext('nazra-pkg-search-path-harden-rollback'));
DO $S_RB$
DECLARE i int; v_fn text; v_cfg text; v_oid oid; v_bad text[] := '{}';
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
    SELECT p.oid, coalesce(array_to_string(p.proconfig,';'),'(none)') INTO v_oid, v_cfg
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_cfg <> 'search_path=public, pg_temp' THEN
      RAISE EXCEPTION 'ROLLBACK_REFUSED: % search_path=% (الحزمة مش مطبقة)', v_fn, v_cfg;
    END IF;
    EXECUTE format('ALTER FUNCTION %s SET search_path TO %L', v_oid::regprocedure, 'public');
  END LOOP;
  FOR i IN 1 .. array_length(v_expected,1) LOOP
    v_fn := v_expected[i];
    SELECT coalesce(array_to_string(p.proconfig,';'),'(none)') INTO v_cfg
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' = v_fn;
    IF v_cfg <> 'search_path=public' THEN v_bad := v_bad || (v_fn||'='||v_cfg); END IF;
  END LOOP;
  IF array_length(v_bad,1) > 0 THEN RAISE EXCEPTION 'ROLLBACK_MISMATCH: %', array_to_string(v_bad,' · '); END IF;
  RAISE NOTICE 'S_RB_OK: رجعنا search_path=public — يعني رجعنا لسطح الخطف زي ما كان';
END
$S_RB$;
