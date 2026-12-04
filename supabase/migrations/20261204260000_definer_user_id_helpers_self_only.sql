-- Definer helpers that take a user id from outside. Every caller found (RLS policies, other
-- functions, src/, edge functions) passes auth.uid() or the signed-in user's own id, so a
-- signed-in caller may now only ask about themselves (admins about anyone). service_role and
-- internal calls (auth.uid() is null) are unchanged.
-- NOT touched: is_tenant_member. Two RLS policies call it with a row column (user_id, tenant_id)
-- instead of auth.uid(), so restricting it would break them. Recorded as a known low-risk item.

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _norm text;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  IF _user_id IS NULL THEN
    RETURN false;
  END IF;

  _tenant := public.get_current_tenant();

  SELECT custom_role_id INTO _role_id
  FROM public.user_roles
  WHERE user_id = _user_id
    AND (_tenant IS NULL OR tenant_id = _tenant)
  ORDER BY created_at DESC
  LIMIT 1;

  IF _role_id IS NULL THEN
    RETURN true;
  END IF;

  _norm := CASE
    WHEN _limit_type IN ('invoice', 'invoice_amount') THEN 'invoice'
    WHEN _limit_type IN ('credit', 'credit_limit')   THEN 'credit'
    WHEN _limit_type IN ('discount')                 THEN 'discount'
    ELSE NULL
  END;

  IF _norm IS NULL THEN
    RETURN true;
  END IF;

  SELECT
    CASE _norm
      WHEN 'invoice'  THEN max_invoice_amount
      WHEN 'credit'   THEN max_credit_limit
      WHEN 'discount' THEN max_discount_percentage
    END
  INTO _max_amount
  FROM public.role_limits
  WHERE role_id = _role_id
    AND (_tenant IS NULL OR tenant_id = _tenant)
  LIMIT 1;

  IF _max_amount IS NULL OR _max_amount = 0 THEN
    RETURN true;
  END IF;

  RETURN _value <= _max_amount;
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _role_id uuid;
  _max_value numeric;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  IF _user_id IS NULL OR _tenant IS NULL THEN RETURN FALSE; END IF;
  
  SELECT custom_role_id INTO _role_id 
  FROM public.user_roles
  WHERE user_id = _user_id AND tenant_id = _tenant
  ORDER BY created_at DESC LIMIT 1;
  
  IF _role_id IS NULL THEN RETURN TRUE; END IF;
  
  SELECT
    CASE _limit_type
      WHEN 'discount' THEN max_discount_percentage
      WHEN 'credit' THEN max_credit_limit
      WHEN 'invoice' THEN max_invoice_amount
      ELSE NULL
    END
  INTO _max_value
  FROM public.role_limits
  WHERE role_id = _role_id AND tenant_id = _tenant
  LIMIT 1;
  
  IF _max_value IS NULL THEN RETURN TRUE; END IF;
  RETURN _amount <= _max_value;
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    _violation RECORD;
    _tenant_id UUID;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
    _tenant_id := get_current_tenant();
    
    FOR _violation IN
        SELECT sr.* FROM sod_rules sr
        WHERE sr.is_active = true
        AND (sr.tenant_id = _tenant_id OR sr.tenant_id IS NULL)
        AND EXISTS (
            SELECT 1 FROM jsonb_array_elements(sr.conflicting_actions) ca
            WHERE ca->>'section' = _section AND ca->>'action' = _action
        )
    LOOP
        IF EXISTS (
            SELECT 1 FROM activity_logs al
            CROSS JOIN jsonb_array_elements(_violation.conflicting_actions) ca
            WHERE al.user_id = _user_id
            AND al.entity_id = _entity_id::TEXT
            AND al.entity_type = ca->>'section'
            AND al.action = ca->>'action'
            AND NOT (ca->>'section' = _section AND ca->>'action' = _action)
        ) THEN
            RETURN jsonb_build_object(
                'violated', true,
                'rule_id', _violation.id,
                'rule_name', _violation.name,
                'message', 'لا يمكنك تنفيذ هذا الإجراء بسبب قواعد فصل المهام: ' || _violation.name
            );
        END IF;
    END LOOP;
    
    RETURN jsonb_build_object('violated', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_permission_matrix(_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cached JSONB;
  _tenant UUID;
BEGIN
  IF auth.uid() IS NOT NULL AND _user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  _tenant := get_current_tenant();
  
  SELECT matrix INTO _cached
  FROM permission_matrix_cache
  WHERE user_id = _user_id AND tenant_id = _tenant AND expires_at > now()
  LIMIT 1;
  
  IF _cached IS NOT NULL THEN RETURN _cached; END IF;
  
  _cached := compute_permission_matrix(_user_id);
  
  INSERT INTO permission_matrix_cache (user_id, tenant_id, matrix, computed_at, expires_at)
  VALUES (_user_id, _tenant, _cached, now(), now() + interval '1 hour')
  ON CONFLICT (user_id, tenant_id) DO UPDATE
  SET matrix = EXCLUDED.matrix, computed_at = EXCLUDED.computed_at, expires_at = EXCLUDED.expires_at;
  
  RETURN _cached;
END;
$function$;

create or replace function public.get_user_tenants(_user_id uuid)
 returns setof uuid language sql stable security definer set search_path to 'public' as $f$
  select tenant_id from public.user_tenants
  where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid())
$f$;

create or replace function public.get_user_tenant_id(_user_id uuid)
 returns uuid language sql stable security definer set search_path to 'public' as $f$
  select tenant_id from public.user_tenants
  where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid())
  order by is_default desc, joined_at asc limit 1
$f$;

create or replace function public.get_platform_role(_user_id uuid default auth.uid())
 returns text language sql stable security definer set search_path to 'public' as $f$
  select role from public.platform_admins
  where user_id = _user_id and is_active = true and (auth.uid() is null or _user_id = auth.uid())
$f$;

create or replace function public.has_any_role(_user_id uuid)
 returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from public.user_roles where user_id = _user_id and (auth.uid() is null or _user_id = auth.uid()))
$f$;
