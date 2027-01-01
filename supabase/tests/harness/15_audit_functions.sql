
-- Real definitions, extracted from supabase/migrations (see check-harness-parity).

drop function if exists public.log_activity();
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

drop function if exists public.track_changes();
CREATE OR REPLACE FUNCTION public.track_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _before jsonb;
  _after jsonb;
  _changed text[] := '{}';
  _record_id uuid;
  _tenant uuid;
  _attempt uuid;
BEGIN
  BEGIN
    _attempt := NULLIF(current_setting('app.attempt_id', true), '')::uuid;
  EXCEPTION WHEN others THEN
    _attempt := NULL;
  END;

  IF TG_OP = 'DELETE' THEN
    _before := to_jsonb(OLD);
    _after := NULL;
    BEGIN
      _record_id := (to_jsonb(OLD)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(OLD)->>'tenant_id','')::uuid, get_current_tenant());
  ELSIF TG_OP = 'INSERT' THEN
    _before := NULL;
    _after := to_jsonb(NEW);
    BEGIN
      _record_id := (to_jsonb(NEW)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(NEW)->>'tenant_id','')::uuid, get_current_tenant());
  ELSE
    IF to_jsonb(NEW) IS NOT DISTINCT FROM to_jsonb(OLD) THEN
      RETURN NEW;
    END IF;

    _before := to_jsonb(OLD);
    _after := to_jsonb(NEW);
    BEGIN
      _record_id := (to_jsonb(NEW)->>'id')::uuid;
    EXCEPTION WHEN others THEN
      _record_id := NULL;
    END;
    _tenant := COALESCE(NULLIF(to_jsonb(NEW)->>'tenant_id','')::uuid, get_current_tenant());

    SELECT array_agg(e.key) INTO _changed
    FROM jsonb_each(_after) e
    WHERE _before -> e.key IS DISTINCT FROM e.value
      AND e.key NOT IN ('updated_at', 'last_activity_at', 'last_communication_at');

    IF _changed IS NULL OR array_length(_changed, 1) IS NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  INSERT INTO public.audit_trail (
    tenant_id, user_id, table_name, record_id, operation,
    before_value, after_value, changed_fields, attempt_id
  ) VALUES (
    _tenant, private.audit_actor(), TG_TABLE_NAME, _record_id, TG_OP,
    _before, _after, _changed, _attempt
  );

  RETURN COALESCE(NEW, OLD);
END;
$$;
