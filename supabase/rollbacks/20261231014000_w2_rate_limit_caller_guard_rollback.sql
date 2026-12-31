-- تراجع W2-05
CREATE OR REPLACE FUNCTION public.check_rate_limit(_user_id uuid, _endpoint text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
END $function$;
