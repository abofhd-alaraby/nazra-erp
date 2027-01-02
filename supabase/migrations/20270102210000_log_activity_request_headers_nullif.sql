-- 20270102210000_log_activity_request_headers_nullif.sql
--
-- FIX: log_activity() aborts every audited write when request.headers is the empty string.
--
--   1  WHAT IS BROKEN. log_activity() reads the client address as
--      current_setting('request.headers', true)::json->>'x-forwarded-for'. In a session that is
--      not PostgREST the setting EXISTS and its value is the empty string, not NULL, and
--      ''::json raises "invalid input syntax for type json". The trigger then stops the
--      INSERT/UPDATE/DELETE before it lands, so every audited write outside PostgREST fails:
--      psql, cron and maintenance jobs, SQL-called functions, tests, and create_journal_reversal
--      (which is why no reversal entry is ever written at all).
--
--   2  THE FIX. One expression, nothing else:
--         nullif(current_setting('request.headers', true), '')::json->>'x-forwarded-for'
--      Empty string becomes NULL, NULL::json is NULL, and ip_address stays NULL exactly as it
--      did for a session that never set the header. A JSON header behaves as before.
--
--   3  TWO BODIES, ON PURPOSE — THE TWO DATABASES ARE ON DIFFERENT LINEAGES.
--      The published database runs a DIFFERENT body of public.log_activity() than this
--      repository: md5 8236cb729c10c6ca1e16d193c6d4d3c9 / 4078 bytes on the published database
--      (read 2027-01-02 14:56 EET), versus bcf4c1df728dc5acb6afda6e34053328 / 4165 bytes built
--      from main 7ae84034. The 87-byte difference is two migrations that are in the repository
--      and NOT on the published database:
--        20270101120000_expense_decision_actor_audit  — actor from private.audit_actor()
--                                                        instead of auth.uid()
--        20270101180000_expense_decision_single_path  — _attempt from app.attempt_id and the
--                                                        correlation_id column in the insert
--      Those are behaviour changes, not part of this bug. This migration therefore does NOT
--      carry them and does NOT downgrade them: each lineage gets the fix applied to ITS OWN
--      body. In a proper ordered deploy (112000 and 118000 run first) the body is the
--      repository one and the repository branch applies, so the fix survives that deploy.
--
--      branch 'published'  8236cb729c10c6ca1e16d193c6d4d3c9 (4078) -> 36263b10eea722fbb5f7658a6bbb8de5 (4090)
--      branch 'repo'       bcf4c1df728dc5acb6afda6e34053328 (4165) -> e80d37574454e6b8b821b3c51b90a628 (4177)
--      branch 'fixed'      either fixed body -> nothing to do (re-run is a no-op)
--
--      Fingerprints are md5(pg_proc.prosrc). Both bodies are written out in full below; this
--      migration never patches a body it has not identified first.
--
--   4  OWNER / ACL / PROCONFIG. Measured on the published database: owner postgres,
--      proacl {postgres=X/postgres} (PUBLIC revoked, authenticated NOT granted),
--      proconfig {search_path=public}, prosecdef true. The published branch restores exactly
--      that. The repository branch leaves owner and ACL alone: the repository's
--      20261204089000_revoke_public_execute grants EXECUTE to authenticated, which the published
--      database does not have — a second, separate deviation, not carried here.
--
--   5  ROLLBACK. supabase/rollbacks/20270102210000_log_activity_request_headers_nullif.rollback.sql
--      puts each lineage back on its own pre-fix body, by fingerprint.
--
--   6  APPLY AS ONE TRANSACTION. Guard, replacement and verification are in one BEGIN/COMMIT.
--
-- Not applied to any database by this file's author.

BEGIN;

-- 1. Identify the body before touching it. An unknown body is a stop, not a replace.
do $guard$
declare
  _md5 text;
  _len int;
  _branch text;
begin
  select md5(p.prosrc), length(p.prosrc) into _md5, _len
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'log_activity'
    and p.prorettype = 'pg_catalog.trigger'::regtype;

  if _md5 is null then
    raise exception 'log_activity(): no trigger function public.log_activity() — refusing to create it blind.';
  end if;

  if _md5 = '8236cb729c10c6ca1e16d193c6d4d3c9' and _len = 4078 then
    _branch := 'published';
  elsif _md5 = 'bcf4c1df728dc5acb6afda6e34053328' and _len = 4165 then
    _branch := 'repo';
  elsif _md5 in ('36263b10eea722fbb5f7658a6bbb8de5', 'e80d37574454e6b8b821b3c51b90a628') then
    _branch := 'fixed';
  else
    raise exception 'log_activity(): body is % (% bytes), which is neither the published body (8236cb729c10c6ca1e16d193c6d4d3c9), nor the repository body (bcf4c1df728dc5acb6afda6e34053328), nor a fixed one. Read it and decide before replacing it.', _md5, _len;
  end if;

  perform set_config('nazra.log_activity_branch', _branch, true);
  raise notice 'log_activity(): body % (% bytes) -> branch %', _md5, _len, _branch;
end
$guard$;

-- 2. Write the branch's own body. Each is complete; neither is a patch on the other.
do $apply$
declare
  _branch text := current_setting('nazra.log_activity_branch', true);
begin
  if _branch = 'published' then
    execute $body$
CREATE OR REPLACE FUNCTION public.log_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    _user_id UUID;
    _action TEXT;
    _old_values JSONB;
    _new_values JSONB;
    _entity_name TEXT;
    _new_jsonb JSONB;
    _old_jsonb JSONB;
BEGIN
    _user_id := auth.uid();
    
    IF TG_OP = 'INSERT' THEN
        _action := 'create';
        _new_jsonb := to_jsonb(NEW);
        _new_values := _new_jsonb;
        _old_values := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
        _action := 'update';
        _old_jsonb := to_jsonb(OLD);
        _new_jsonb := to_jsonb(NEW);
        _old_values := _old_jsonb;
        _new_values := _new_jsonb;
    ELSIF TG_OP = 'DELETE' THEN
        _action := 'delete';
        _old_jsonb := to_jsonb(OLD);
        _old_values := _old_jsonb;
        _new_values := NULL;
        _new_jsonb := NULL;
    END IF;
    
    -- Try to get entity name from JSONB representation
    _entity_name := COALESCE(
        CASE WHEN _new_jsonb IS NOT NULL THEN
            CASE 
                WHEN _new_jsonb ? 'name' THEN _new_jsonb->>'name'
                WHEN _new_jsonb ? 'full_name' THEN _new_jsonb->>'full_name'
                WHEN _new_jsonb ? 'invoice_number' THEN _new_jsonb->>'invoice_number'
                WHEN _new_jsonb ? 'order_number' THEN _new_jsonb->>'order_number'
                WHEN _new_jsonb ? 'quotation_number' THEN _new_jsonb->>'quotation_number'
                WHEN _new_jsonb ? 'payment_number' THEN _new_jsonb->>'payment_number'
                WHEN _new_jsonb ? 'expense_number' THEN _new_jsonb->>'expense_number'
                WHEN _new_jsonb ? 'transaction_number' THEN _new_jsonb->>'transaction_number'
                WHEN _new_jsonb ? 'journal_number' THEN _new_jsonb->>'journal_number'
                WHEN _new_jsonb ? 'title' THEN _new_jsonb->>'title'
                WHEN _new_jsonb ? 'slug' THEN _new_jsonb->>'slug'
                WHEN _new_jsonb ? 'endpoint' THEN _new_jsonb->>'endpoint'
                WHEN _new_jsonb ? 'entity_type' THEN _new_jsonb->>'entity_type'
                ELSE NULL
            END
        ELSE NULL
        END,
        CASE WHEN _old_jsonb IS NOT NULL THEN
            CASE 
                WHEN _old_jsonb ? 'name' THEN _old_jsonb->>'name'
                WHEN _old_jsonb ? 'full_name' THEN _old_jsonb->>'full_name'
                WHEN _old_jsonb ? 'invoice_number' THEN _old_jsonb->>'invoice_number'
                WHEN _old_jsonb ? 'order_number' THEN _old_jsonb->>'order_number'
                WHEN _old_jsonb ? 'quotation_number' THEN _old_jsonb->>'quotation_number'
                WHEN _old_jsonb ? 'payment_number' THEN _old_jsonb->>'payment_number'
                WHEN _old_jsonb ? 'expense_number' THEN _old_jsonb->>'expense_number'
                WHEN _old_jsonb ? 'transaction_number' THEN _old_jsonb->>'transaction_number'
                WHEN _old_jsonb ? 'journal_number' THEN _old_jsonb->>'journal_number'
                WHEN _old_jsonb ? 'title' THEN _old_jsonb->>'title'
                WHEN _old_jsonb ? 'slug' THEN _old_jsonb->>'slug'
                WHEN _old_jsonb ? 'endpoint' THEN _old_jsonb->>'endpoint'
                WHEN _old_jsonb ? 'entity_type' THEN _old_jsonb->>'entity_type'
                ELSE 'N/A'
            END
        ELSE 'N/A'
        END
    );
    
    INSERT INTO activity_logs (
        user_id,
        action,
        entity_type,
        entity_id,
        entity_name,
        old_values,
        new_values,
        ip_address,
        tenant_id
    ) VALUES (
        COALESCE(_user_id, '00000000-0000-0000-0000-000000000000'::UUID),
        _action,
        TG_TABLE_NAME,
        COALESCE(
            CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'id')::UUID 
            ELSE (_new_jsonb->>'id')::UUID END,
            '00000000-0000-0000-0000-000000000000'::UUID
        )::TEXT,
        _entity_name,
        _old_values,
        _new_values,
        nullif(current_setting('request.headers', true), '')::json->>'x-forwarded-for',
        CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'tenant_id')::UUID 
        ELSE (_new_jsonb->>'tenant_id')::UUID END
    );
    
    RETURN COALESCE(NEW, OLD);
END;
$$;
$body$;
  elsif _branch = 'repo' then
    execute $body$
CREATE OR REPLACE FUNCTION public.log_activity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    _user_id UUID;
    _action TEXT;
    _old_values JSONB;
    _new_values JSONB;
    _entity_name TEXT;
    _new_jsonb JSONB;
    _old_jsonb JSONB;
    _attempt UUID;
BEGIN
    _user_id := private.audit_actor();
    BEGIN
        _attempt := NULLIF(current_setting('app.attempt_id', true), '')::UUID;
    EXCEPTION WHEN others THEN
        _attempt := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        _action := 'create';
        _new_jsonb := to_jsonb(NEW);
        _new_values := _new_jsonb;
        _old_values := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
        _action := 'update';
        _old_jsonb := to_jsonb(OLD);
        _new_jsonb := to_jsonb(NEW);
        _old_values := _old_jsonb;
        _new_values := _new_jsonb;
    ELSIF TG_OP = 'DELETE' THEN
        _action := 'delete';
        _old_jsonb := to_jsonb(OLD);
        _old_values := _old_jsonb;
        _new_values := NULL;
        _new_jsonb := NULL;
    END IF;

    _entity_name := COALESCE(
        CASE WHEN _new_jsonb IS NOT NULL THEN
            CASE
                WHEN _new_jsonb ? 'name' THEN _new_jsonb->>'name'
                WHEN _new_jsonb ? 'full_name' THEN _new_jsonb->>'full_name'
                WHEN _new_jsonb ? 'invoice_number' THEN _new_jsonb->>'invoice_number'
                WHEN _new_jsonb ? 'order_number' THEN _new_jsonb->>'order_number'
                WHEN _new_jsonb ? 'quotation_number' THEN _new_jsonb->>'quotation_number'
                WHEN _new_jsonb ? 'payment_number' THEN _new_jsonb->>'payment_number'
                WHEN _new_jsonb ? 'expense_number' THEN _new_jsonb->>'expense_number'
                WHEN _new_jsonb ? 'transaction_number' THEN _new_jsonb->>'transaction_number'
                WHEN _new_jsonb ? 'journal_number' THEN _new_jsonb->>'journal_number'
                WHEN _new_jsonb ? 'title' THEN _new_jsonb->>'title'
                WHEN _new_jsonb ? 'slug' THEN _new_jsonb->>'slug'
                WHEN _new_jsonb ? 'endpoint' THEN _new_jsonb->>'endpoint'
                WHEN _new_jsonb ? 'entity_type' THEN _new_jsonb->>'entity_type'
                ELSE NULL
            END
        ELSE NULL
        END,
        CASE WHEN _old_jsonb IS NOT NULL THEN
            CASE
                WHEN _old_jsonb ? 'name' THEN _old_jsonb->>'name'
                WHEN _old_jsonb ? 'full_name' THEN _old_jsonb->>'full_name'
                WHEN _old_jsonb ? 'invoice_number' THEN _old_jsonb->>'invoice_number'
                WHEN _old_jsonb ? 'order_number' THEN _old_jsonb->>'order_number'
                WHEN _old_jsonb ? 'quotation_number' THEN _old_jsonb->>'quotation_number'
                WHEN _old_jsonb ? 'payment_number' THEN _old_jsonb->>'payment_number'
                WHEN _old_jsonb ? 'expense_number' THEN _old_jsonb->>'expense_number'
                WHEN _old_jsonb ? 'transaction_number' THEN _old_jsonb->>'transaction_number'
                WHEN _old_jsonb ? 'journal_number' THEN _old_jsonb->>'journal_number'
                WHEN _old_jsonb ? 'title' THEN _old_jsonb->>'title'
                WHEN _old_jsonb ? 'slug' THEN _old_jsonb->>'slug'
                WHEN _old_jsonb ? 'endpoint' THEN _old_jsonb->>'endpoint'
                WHEN _old_jsonb ? 'entity_type' THEN _old_jsonb->>'entity_type'
                ELSE 'N/A'
            END
        ELSE 'N/A'
        END
    );

    INSERT INTO activity_logs (
        user_id, action, entity_type, entity_id, entity_name,
        old_values, new_values, ip_address, tenant_id, correlation_id
    ) VALUES (
        COALESCE(_user_id, '00000000-0000-0000-0000-000000000000'::UUID),
        _action,
        TG_TABLE_NAME,
        COALESCE(
            CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'id')::UUID
            ELSE (_new_jsonb->>'id')::UUID END,
            '00000000-0000-0000-0000-000000000000'::UUID
        )::TEXT,
        _entity_name,
        _old_values,
        _new_values,
        nullif(current_setting('request.headers', true), '')::json->>'x-forwarded-for',
        CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'tenant_id')::UUID
        ELSE (_new_jsonb->>'tenant_id')::UUID END,
        _attempt
    );

    RETURN COALESCE(NEW, OLD);
END;
$function$;
$body$;
  end if;
end
$apply$;

-- 3. Owner and ACL, published branch only, to the values measured on the published database.
do $acl$
begin
  if current_setting('nazra.log_activity_branch', true) = 'published' then
    execute 'alter function public.log_activity() owner to postgres';
    execute 'revoke all on function public.log_activity() from public';
    execute 'revoke all on function public.log_activity() from anon';
  end if;
end
$acl$;

-- 4. Prove the result: the branch's fixed body, the 22 triggers that call it, and on the
--    published branch the owner/ACL/proconfig measured on the published database.
do $verify$
declare
  _branch text := current_setting('nazra.log_activity_branch', true);
  _md5 text;
  _len int;
  _acl text;
  _owner text;
  _proconfig text[];
  _triggers int;
  _disabled int;
begin
  select md5(p.prosrc), length(p.prosrc), coalesce(array_to_string(p.proacl, '|'), '(default)'),
         pg_get_userbyid(p.proowner), p.proconfig
    into _md5, _len, _acl, _owner, _proconfig
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'log_activity'
    and p.prorettype = 'pg_catalog.trigger'::regtype;

  if _branch = 'published' and (_md5 <> '36263b10eea722fbb5f7658a6bbb8de5' or _len <> 4090) then
    raise exception 'log_activity(): published branch ended at % (% bytes), expected 36263b10eea722fbb5f7658a6bbb8de5 (4090).', _md5, _len;
  end if;
  if _branch = 'repo' and (_md5 <> 'e80d37574454e6b8b821b3c51b90a628' or _len <> 4177) then
    raise exception 'log_activity(): repository branch ended at % (% bytes), expected e80d37574454e6b8b821b3c51b90a628 (4177).', _md5, _len;
  end if;
  if _branch = 'fixed' and _md5 not in ('36263b10eea722fbb5f7658a6bbb8de5', 'e80d37574454e6b8b821b3c51b90a628') then
    raise exception 'log_activity(): expected an already-fixed body, found % (% bytes).', _md5, _len;
  end if;

  if _branch = 'published' then
    if _owner <> 'postgres' or _acl <> 'postgres=X/postgres' then
      raise exception 'log_activity(): owner/acl are % / %, expected postgres / postgres=X/postgres.', _owner, _acl;
    end if;
    if _proconfig is null or array_to_string(_proconfig, ',') <> 'search_path=public' then
      raise exception 'log_activity(): proconfig is %, expected search_path=public.', coalesce(array_to_string(_proconfig, ','), '(none)');
    end if;
  end if;

  select count(*), count(*) filter (where t.tgenabled = 'D') into _triggers, _disabled
  from pg_trigger t join pg_proc p on p.oid = t.tgfoid
  where p.proname = 'log_activity';
  if _triggers <> 22 then
    raise exception 'log_activity(): % triggers call it, expected 22. A shared audit trigger went missing in this transaction.', _triggers;
  end if;
  if _disabled <> 0 then
    raise exception 'log_activity(): % of its triggers are disabled.', _disabled;
  end if;
end
$verify$;

COMMIT;
