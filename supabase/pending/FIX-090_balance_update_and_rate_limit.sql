-- FIX-090 (PENDING, NOT APPLIED): two service_role-only RPCs that the edge functions call and that were broken or open.
-- 1) atomic_customer_balance_update(_customer_id, _amount) was executable by every signed-in user and had no permission check:
--    measured 2026-12-04 14:09 (ROLLBACK) a sales user lowered a customer balance 9000.00 -> 8000.00. process-payment (service_role) calls it with a
--    THIRD argument _tenant_id, which never matched the 2-argument function, and swallows the error ("Don't fail - payment was created"), so
--    customer balances never moved. New signature (_customer_id, _amount, _tenant_id): the customer must belong to _tenant_id, else 42501.
--    EXECUTE for service_role only. The old 2-argument function is dropped (no other caller: grep of src, edge functions, and pg_proc).
-- 2) check_rate_limit(_user_id, _endpoint): called with the service key by 7 edge functions, where service_role had no EXECUTE (and get_current_tenant()
--    is NULL for it). rate_limits has 0 rows: the limit never ran. Tenant now comes from the membership of _user_id. EXECUTE for service_role only:
--    a signed-in user could previously pass any _user_id and drain that user's tokens.
-- Edge function code (fail closed, user clients for has_role/check_section_permission) is in the branch fix/edge-function-rpc-fixes, not in this file.
-- Rollback: NOT RECOMMENDED. It would bring back the old OPEN functions (any signed-in user could change any customer balance or drain another user's rate-limit tokens). Move forward with a fix instead.

DROP FUNCTION IF EXISTS public.atomic_customer_balance_update(uuid, numeric);

CREATE OR REPLACE FUNCTION public.atomic_customer_balance_update(_customer_id uuid, _amount numeric, _tenant_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF _tenant_id IS NULL THEN RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501'; END IF;
  IF _amount IS NULL THEN RAISE EXCEPTION 'Amount is required' USING ERRCODE = '22004'; END IF;
  UPDATE public.customers
     SET current_balance = COALESCE(current_balance, 0) - _amount
   WHERE id = _customer_id AND tenant_id = _tenant_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found in tenant' USING ERRCODE = '42501'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.atomic_customer_balance_update(uuid, numeric, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.atomic_customer_balance_update(uuid, numeric, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.check_rate_limit(_user_id uuid, _endpoint text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    _config RECORD;
    _current RECORD;
    _now TIMESTAMPTZ := clock_timestamp();
    _tokens_to_add INTEGER;
    _new_tokens INTEGER;
    _tenant uuid;
BEGIN
    IF _user_id IS NULL THEN RAISE EXCEPTION 'RATE_LIMIT_NO_USER' USING ERRCODE = 'P0001'; END IF;

    SELECT * INTO _config FROM rate_limit_config
     WHERE endpoint = _endpoint AND is_active = true
     ORDER BY tier = 'default' ASC LIMIT 1;
    -- Fail closed: an endpoint with no active config, or a config with a zero/negative limit or window, is a setup error (edge functions answer 503).
    IF NOT FOUND THEN RAISE EXCEPTION 'RATE_LIMIT_ENDPOINT_NOT_CONFIGURED: %', _endpoint USING ERRCODE = 'P0001'; END IF;
    IF COALESCE(_config.max_requests, 0) <= 0 OR COALESCE(_config.window_seconds, 0) <= 0 THEN
        RAISE EXCEPTION 'RATE_LIMIT_CONFIG_INVALID: %', _endpoint USING ERRCODE = 'P0001';
    END IF;

    -- Concurrency: unique index rate_limits_user_id_endpoint_key (user_id, endpoint) exists (measured). Two first requests: one inserts, the other
    -- does nothing, then both lock the single row with FOR UPDATE and consume in turn.
    SELECT ut.tenant_id INTO _tenant FROM public.user_tenants ut
     WHERE ut.user_id = _user_id AND ut.is_default = true LIMIT 1;
    INSERT INTO rate_limits (user_id, tenant_id, endpoint, tokens_remaining, last_refill)
    VALUES (_user_id, _tenant, _endpoint, _config.max_requests, _now)
    ON CONFLICT (user_id, endpoint) DO NOTHING;

    SELECT * INTO _current FROM rate_limits WHERE user_id = _user_id AND endpoint = _endpoint FOR UPDATE;

    _tokens_to_add := FLOOR(EXTRACT(EPOCH FROM (_now - _current.last_refill)) / _config.window_seconds * _config.max_requests);
    _new_tokens := LEAST(_config.max_requests, _current.tokens_remaining + GREATEST(_tokens_to_add, 0));
    IF _new_tokens <= 0 THEN RETURN false; END IF;

    UPDATE rate_limits
       SET tokens_remaining = _new_tokens - 1,
           last_refill = CASE WHEN _tokens_to_add > 0 THEN _now ELSE last_refill END
     WHERE user_id = _user_id AND endpoint = _endpoint;
    RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.check_rate_limit(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_rate_limit(uuid, text) TO service_role;
