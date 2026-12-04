begin;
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

-- Rollback (docs only): re-GRANT ALL ON public.user_2fa_settings TO authenticated; GRANT EXECUTE ON decrypt_totp_secret TO authenticated; DROP the four totp_* functions and user_2fa_state.
-- Rolling back reopens the secret read/write; do not roll back, go forward.

insert into user_2fa_settings(user_id,secret_key,backup_codes,is_enabled) values ('b0af4b0d-46f7-471b-9be1-54083efd707e','ZZCTRLSECRET',array['ZZ1'],true);
select set_config('request.jwt.claims','{"sub":"b0af4b0d-46f7-471b-9be1-54083efd707e","role":"authenticated"}',true) is not null as x;
\echo T1 owner reads safe columns
set local role authenticated;
savepoint s0; select is_enabled from user_2fa_settings; rollback to s0;
\echo T2 owner reads secret_key (expect permission denied)
savepoint a; select secret_key from user_2fa_settings; rollback to a;
savepoint b; update user_2fa_settings set is_enabled=false; rollback to b;
savepoint c; delete from user_2fa_settings; rollback to c;
savepoint d; insert into user_2fa_settings(user_id) values ('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to d;
savepoint e; select public.decrypt_totp_secret('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to e;
savepoint f; select public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to f;
reset role;
\echo T3 lockout: 5 failures
set local role service_role;
select 'f1', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f2', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f3', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f4', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f5 (locks)', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e') is not null as locked;
select 'check_lock set', public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e') is not null;
select 'clear', public.totp_clear_failures('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'check_lock after clear', public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e') is null as unlocked;
\echo T4 replay counter
select 'c=100', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',100);
select 'c=100 again', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',100);
select 'c=99', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',99);
select 'c=101', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',101);
rollback;
select 'left', count(*) from user_2fa_settings where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
select 'state table exists after rollback', to_regclass('public.user_2fa_state') is not null;
