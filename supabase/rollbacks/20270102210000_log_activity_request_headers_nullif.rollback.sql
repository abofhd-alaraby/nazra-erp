-- 20270102210000_log_activity_request_headers_nullif.rollback.sql
--
-- Rollback for supabase/migrations/20270102210000_log_activity_request_headers_nullif.sql
--
-- Puts each lineage back on its own pre-fix body, by fingerprint:
--   published  36263b10eea722fbb5f7658a6bbb8de5 (4090) -> 8236cb729c10c6ca1e16d193c6d4d3c9 (4078)
--   repo       e80d37574454e6b8b821b3c51b90a628 (4177) -> bcf4c1df728dc5acb6afda6e34053328 (4165)
-- Any other body is refused, so this cannot overwrite a definition it was not written against.
--
-- Consequence: every non-PostgREST caller fails again on any audited write with
-- "invalid input syntax for type json" — create_journal_reversal included.
--
-- Apply as one transaction.

BEGIN;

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

  if _md5 = '36263b10eea722fbb5f7658a6bbb8de5' and _len = 4090 then
    _branch := 'published';
  elsif _md5 = 'e80d37574454e6b8b821b3c51b90a628' and _len = 4177 then
    _branch := 'repo';
  elsif _md5 in ('8236cb729c10c6ca1e16d193c6d4d3c9', 'bcf4c1df728dc5acb6afda6e34053328') then
    _branch := 'already-rolled-back';
  else
    raise exception 'rollback: log_activity() body is % (% bytes), not a fixed body (36263b10eea722fbb5f7658a6bbb8de5 / e80d37574454e6b8b821b3c51b90a628). Refusing to overwrite it.', _md5, _len;
  end if;

  perform set_config('nazra.log_activity_rollback', _branch, true);
  raise notice 'rollback: body % (% bytes) -> %', _md5, _len, _branch;
end
$guard$;

do $apply$
declare
  _branch text := current_setting('nazra.log_activity_rollback', true);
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
        current_setting('request.headers', true)::json->>'x-forwarded-for',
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
        current_setting('request.headers', true)::json->>'x-forwarded-for',
        CASE WHEN TG_OP = 'DELETE' THEN (_old_jsonb->>'tenant_id')::UUID
        ELSE (_new_jsonb->>'tenant_id')::UUID END,
        _attempt
    );

    RETURN COALESCE(NEW, OLD);
END;
$$;
$body$;
  end if;
end
$apply$;

do $acl$
begin
  if current_setting('nazra.log_activity_rollback', true) = 'published' then
    execute 'alter function public.log_activity() owner to postgres';
    execute 'revoke all on function public.log_activity() from public';
    execute 'revoke all on function public.log_activity() from anon';
  end if;
end
$acl$;

do $verify$
declare
  _branch text := current_setting('nazra.log_activity_rollback', true);
  _md5 text;
  _len int;
begin
  select md5(p.prosrc), length(p.prosrc) into _md5, _len
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'log_activity'
    and p.prorettype = 'pg_catalog.trigger'::regtype;

  if _branch = 'published' and (_md5 <> '8236cb729c10c6ca1e16d193c6d4d3c9' or _len <> 4078) then
    raise exception 'rollback: ended at % (% bytes), expected 8236cb729c10c6ca1e16d193c6d4d3c9 (4078).', _md5, _len;
  end if;
  if _branch = 'repo' and (_md5 <> 'bcf4c1df728dc5acb6afda6e34053328' or _len <> 4165) then
    raise exception 'rollback: ended at % (% bytes), expected bcf4c1df728dc5acb6afda6e34053328 (4165).', _md5, _len;
  end if;
end
$verify$;

COMMIT;
