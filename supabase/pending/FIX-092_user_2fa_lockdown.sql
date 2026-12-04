-- ===== MANDATORY ORDER (do not reorder) =====
-- Step 1: deploy the front end with the 2FA screen and its verify-totp calls removed (branch fix/remove-2fa-screen).
-- Step 2: undeploy the verify-totp edge function (one function, explicit --project-ref duturldzxmligtqhnzwx).
-- Step 3: only then run this file (REVOKE + drop policies).
-- FORBIDDEN: running this file before step 2. The deployed old verify-totp reads user_2fa_settings as the user client; once the REVOKE lands
-- the read is denied, settings?.is_enabled is falsy, and it returns verified=true for everyone (2FA looks on but is open) and the setup page breaks.
-- GATE (a verifiable fact, not advice): this file may run only with evidence that verify-totp is undeployed AND no caller remains.
--   Evidence 1: the deployed function list for project duturldzxmligtqhnzwx does not contain verify-totp (literal output of the list command).
--   Evidence 2: git grep for verify-totp and user_2fa on the deployed commit shows no caller in src (only tests, docs, migrations, the function folder itself).
--   Without both, do not run it.
-- Not run, not applied. Needs the engineer's review and Mohamed's go, with a coordinated window.

-- FIX-092 (PENDING, NOT APPLIED): lock user_2fa_settings so only the verify-totp edge function (service_role) can write it or read the secrets.
-- Before-state (measured 2026-12-04 14:42, /downloads/user_2fa_settings-catalog.txt): relacl = {postgres=arwdDxtm/postgres,authenticated=arwdDxtm/postgres,service_role=arwdDxtm/postgres};
-- column ACLs: authenticated=r on id,user_id,is_enabled,enabled_at,last_used_at,created_at only; RLS on, 4 policies (own row insert/update/delete/select) which this file drops (restore text in the catalog file).
-- Measured in ROLLBACK: the owner could read secret_key and backup_codes, set is_enabled=false and delete the row with plain table grants.
-- Save this before-state before applying (rule: save before any change).

-- 1) Table access: the client gets nothing on this table (status is read through the verify-totp edge function, action 'status').
--    RLS stays ON with no policy, so even a future accidental grant returns no rows.
REVOKE ALL ON public.user_2fa_settings FROM authenticated, anon;
REVOKE SELECT (id, user_id, is_enabled, enabled_at, last_used_at, created_at) ON public.user_2fa_settings FROM authenticated;
DROP POLICY IF EXISTS "Users delete own 2fa rows" ON public.user_2fa_settings;
DROP POLICY IF EXISTS "Users insert own 2fa rows" ON public.user_2fa_settings;
DROP POLICY IF EXISTS "Users update own 2fa rows" ON public.user_2fa_settings;
DROP POLICY IF EXISTS user_2fa_self_status_select ON public.user_2fa_settings;
-- A new secret is stored as PENDING and promoted by enable only after a code computed from it.
ALTER TABLE public.user_2fa_settings ADD COLUMN IF NOT EXISTS pending_secret_key text, ADD COLUMN IF NOT EXISTS pending_backup_codes text[];

-- 2) The decrypt function is not used by any code and lets any user (and any admin) read secrets: service_role only.
--    (kept in FIX-092 per partner 14:47; its origin and the other findings are tracked as a separate catalog item.)
REVOKE EXECUTE ON FUNCTION public.decrypt_totp_secret(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.decrypt_totp_secret(uuid) TO service_role;

-- 3) Failure lockout + replay counter, separate from the request limiter.
CREATE TABLE IF NOT EXISTS public.user_2fa_state (
  user_id uuid PRIMARY KEY,
  failed_count integer NOT NULL DEFAULT 0,
  locked_until timestamptz,
  last_counter bigint,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.user_2fa_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_2fa_state FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_2fa_state TO service_role;

CREATE OR REPLACE FUNCTION public.totp_check_lock(_user_id uuid) RETURNS timestamptz
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT locked_until FROM public.user_2fa_state WHERE user_id = _user_id AND locked_until > clock_timestamp()
$$;

-- 5 wrong codes lock for 15 minutes; a failure after an expired lock restarts the count at 1.
CREATE OR REPLACE FUNCTION public.totp_register_failure(_user_id uuid) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE _row public.user_2fa_state%ROWTYPE; _count integer; _lock timestamptz;
BEGIN
  INSERT INTO public.user_2fa_state(user_id) VALUES (_user_id) ON CONFLICT (user_id) DO NOTHING;
  SELECT * INTO _row FROM public.user_2fa_state WHERE user_id = _user_id FOR UPDATE;
  IF _row.locked_until IS NOT NULL AND _row.locked_until <= clock_timestamp() THEN _count := 1; ELSE _count := _row.failed_count + 1; END IF;
  _lock := CASE WHEN _count >= 5 THEN clock_timestamp() + interval '15 minutes' ELSE NULL END;
  UPDATE public.user_2fa_state SET failed_count = _count, locked_until = _lock, updated_at = clock_timestamp() WHERE user_id = _user_id;
  RETURN _lock;
END $$;

CREATE OR REPLACE FUNCTION public.totp_clear_failures(_user_id uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  UPDATE public.user_2fa_state SET failed_count = 0, locked_until = NULL, updated_at = clock_timestamp() WHERE user_id = _user_id
$$;

-- A TOTP time step is accepted once: returns true only when _counter is greater than the last accepted one.
CREATE OR REPLACE FUNCTION public.totp_consume_counter(_user_id uuid, _counter bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE _n integer;
BEGIN
  INSERT INTO public.user_2fa_state(user_id) VALUES (_user_id) ON CONFLICT (user_id) DO NOTHING;
  UPDATE public.user_2fa_state SET last_counter = _counter, updated_at = clock_timestamp()
   WHERE user_id = _user_id AND (last_counter IS NULL OR last_counter < _counter);
  GET DIAGNOSTICS _n = ROW_COUNT;
  RETURN _n = 1;
END $$;

REVOKE EXECUTE ON FUNCTION public.totp_check_lock(uuid), public.totp_register_failure(uuid), public.totp_clear_failures(uuid), public.totp_consume_counter(uuid, bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.totp_check_lock(uuid), public.totp_register_failure(uuid), public.totp_clear_failures(uuid), public.totp_consume_counter(uuid, bigint) TO service_role;

-- Rollback (docs only): re-GRANT ALL ON public.user_2fa_settings TO authenticated; DROP the four totp_* functions and user_2fa_state.
-- Rolling back reopens the secret read/write; do not roll back, go forward.
