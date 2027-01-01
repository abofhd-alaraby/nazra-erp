-- 20261204075100_missing_objects_functions_triggers
-- Dated 20261204075100, before the migrations that revoke or alter these functions (20261204089000 and
-- later), so a database built from scratch has them first. Idempotent: no effect on the live database.
-- Functions and triggers that existed in the live database but had no migration in this repo
-- (some had a hand-applied script under supabase/repairs). Bodies are the live definitions,
-- read with pg_get_functiondef; execute grants copy the live ACLs.
-- Idempotent: CREATE OR REPLACE and DROP TRIGGER IF EXISTS. On the live database this changes nothing.
--
-- Not included on purpose: the old 2-argument atomic_customer_balance_update, _resolve_open_period,
-- is_period_closed, create_journal_for_delivery_note and create_journal_for_goods_receipt exist in
-- older migrations but not in the live database.

-- private.enforce_field(p_fn text, p_field text, p_sent text, p_server text, p_tenant uuid, p_doc uuid)
CREATE OR REPLACE FUNCTION private.enforce_field(p_fn text, p_field text, p_sent text, p_server text, p_tenant uuid, p_doc uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
  IF p_sent IS NULL OR p_sent IS NOT DISTINCT FROM p_server THEN RETURN; END IF;
  INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
  VALUES ('field_ignored', p_fn, p_field, p_sent, p_server, auth.uid(), p_tenant, p_doc);
  IF private.field_policy_phase() = 'reject' THEN
    RAISE EXCEPTION 'FIELD_NOT_ALLOWED: %', p_field USING ERRCODE = '42501';
  END IF;
END $function$
;

revoke all on function private.enforce_field(text, text, text, text, uuid, uuid) from public, anon, authenticated, service_role;

-- private.field_policy_phase()
CREATE OR REPLACE FUNCTION private.field_policy_phase()
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$ SELECT 'observe'::text $function$
;

revoke all on function private.field_policy_phase() from public, anon, authenticated, service_role;

-- private.log_totals_mismatch(p_fn text, p_hdr jsonb, p_items jsonb, p_tenant uuid, p_doc uuid)
CREATE OR REPLACE FUNCTION private.log_totals_mismatch(p_fn text, p_hdr jsonb, p_items jsonb, p_tenant uuid, p_doc uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE s numeric; h numeric;
BEGIN
  IF p_hdr ? 'total_amount' AND (p_hdr ? 'subtotal') THEN
    h := (p_hdr->>'subtotal')::numeric - COALESCE((p_hdr->>'discount_amount')::numeric,0) + COALESCE((p_hdr->>'tax_amount')::numeric,0);
    IF abs(h - (p_hdr->>'total_amount')::numeric) > 0.01 THEN
      INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
      VALUES ('total_mismatch', p_fn, 'total_amount', p_hdr->>'total_amount', h::text, auth.uid(), p_tenant, p_doc);
    END IF;
  END IF;
  IF jsonb_typeof(p_items)='array' AND p_hdr ? 'subtotal' THEN
    SELECT COALESCE(sum((it->>'total_price')::numeric),0) INTO s FROM jsonb_array_elements(p_items) it;
    IF abs(s - (p_hdr->>'subtotal')::numeric) > 0.01 THEN
      INSERT INTO private.security_events(kind, fn, field, sent, server_value, user_id, tenant_id, doc_id)
      VALUES ('subtotal_mismatch', p_fn, 'subtotal', p_hdr->>'subtotal', s::text, auth.uid(), p_tenant, p_doc);
    END IF;
  END IF;
END $function$
;

revoke all on function private.log_totals_mismatch(text, jsonb, jsonb, uuid, uuid) from public, anon, authenticated, service_role;

-- private.state_log_purge(p_days integer)
CREATE OR REPLACE FUNCTION private.state_log_purge(p_days integer DEFAULT 14)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE n bigint;
BEGIN DELETE FROM private.state_log WHERE at < now() - make_interval(days => p_days); GET DIAGNOSTICS n = ROW_COUNT; RETURN n; END $function$
;

revoke all on function private.state_log_purge(integer) from public, anon, authenticated, service_role;

-- private.state_log_trg()
CREATE OR REPLACE FUNCTION private.state_log_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  _prot text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id','subtotal','total_amount',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _state text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _o jsonb := CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END;
  _n jsonb := CASE WHEN TG_OP IN ('UPDATE','INSERT') THEN to_jsonb(NEW) END;
  _ref jsonb := COALESCE(_o, _n);
  _id uuid := (COALESCE(_o, _n)->>'id')::uuid;
  _st text := COALESCE(_o, _n)->>'status';
  _changed text[] := '{}';
  _c text; _locked boolean := false; _writer text; _verdict text; _ov jsonb := '{}'; _nv jsonb := '{}';
BEGIN
  BEGIN
    _writer := NULLIF(current_setting('app.writer', true), '');
    IF TG_OP = 'UPDATE' THEN
      FOREACH _c IN ARRAY _prot LOOP
        IF _o ? _c AND (_o->_c) IS DISTINCT FROM (_n->_c) THEN
          _changed := _changed || _c; _ov := _ov || jsonb_build_object(_c, _o->_c); _nv := _nv || jsonb_build_object(_c, _n->_c);
        END IF;
      END LOOP;
      IF cardinality(_changed) = 0 THEN RETURN NULL; END IF;
    END IF;

    _locked := CASE TG_TABLE_NAME
      WHEN 'invoices'          THEN _st = 'completed' OR private.has_posted_journal('invoice', _id)
      WHEN 'purchase_invoices' THEN _st IN ('posted','paid')
      WHEN 'goods_receipts'    THEN _st = 'posted'
      WHEN 'delivery_notes'    THEN _st IN ('in_transit','delivered')
      WHEN 'sales_orders'      THEN _st = 'completed'
      WHEN 'purchase_orders'   THEN _st = 'completed'
      WHEN 'quotations'        THEN _st = 'completed'
      WHEN 'quotes'            THEN _st = 'converted'
      ELSE false END;

    IF TG_OP = 'INSERT' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF COALESCE(_n->>'status','draft') NOT IN ('draft','pending')
         OR COALESCE((_n->>'paid_amount')::numeric,0) <> 0
         OR COALESCE(_n->>'payment_status','pending') <> 'pending' THEN _verdict := 'would_reject_insert';
      ELSE RETURN NULL; END IF;
      _nv := jsonb_build_object('status',_n->'status','payment_status',_n->'payment_status','paid_amount',_n->'paid_amount','created_by',_n->'created_by');
    ELSIF TG_OP = 'DELETE' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSE RETURN NULL; END IF;
      _ov := jsonb_build_object('status', _o->'status');
    ELSE
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSIF _changed && _state THEN _verdict := 'would_reject_unflagged';
      ELSE _verdict := 'allow'; END IF;
    END IF;

    PERFORM private.state_log_write(TG_TABLE_NAME, TG_OP, _id, NULLIF(_ref->>'tenant_id','')::uuid, _changed, _ov, _nv,
      auth.uid(), current_user::text, COALESCE(NULLIF(current_setting('request.jwt.claim.role', true),''), NULLIF(current_setting('request.jwt.claims', true),'')::jsonb->>'role'), _writer, _locked, _verdict);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'state_log_trg failed (ignored, log-only): %', SQLERRM;
  END;
  RETURN NULL;
END $function$
;

revoke all on function private.state_log_trg() from public, anon, authenticated, service_role;

-- private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[], p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text)
CREATE OR REPLACE FUNCTION private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[], p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  INSERT INTO private.state_log(tbl, op, row_id, tenant_id, changed, old_vals, new_vals, auth_uid, db_user, jwt_role, writer, doc_locked, verdict)
  VALUES (p_tbl, p_op, p_row, p_tenant, p_changed, p_old, p_new, p_uid, p_user, p_jwt, p_writer, p_locked, p_verdict);
$function$
;

revoke all on function private.state_log_write(text, text, uuid, uuid, text[], jsonb, jsonb, uuid, text, text, text, boolean, text) from public, anon, authenticated, service_role;
grant execute on function private.state_log_write(text, text, uuid, uuid, text[], jsonb, jsonb, uuid, text, text, text, boolean, text) to authenticated, service_role;

-- public.admin_users_overview()
CREATE OR REPLACE FUNCTION public.admin_users_overview()
 RETURNS TABLE(user_id uuid, email text, full_name text, role text, custom_role text, last_sign_in_at timestamp with time zone, created_at timestamp with time zone, is_active boolean, phone text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tenant uuid;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'not authorized';
  end if;

  v_tenant := public.get_current_tenant();

  return query
    select u.id,
           u.email::text,
           coalesce(p.full_name, u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1))::text,
           ur.role::text,
           cr.name,
           u.last_sign_in_at,
           u.created_at,
           coalesce(p.is_active, true),
           p.phone
      from auth.users u
      left join public.profiles p on p.id = u.id
      left join public.user_roles ur on ur.user_id = u.id and ur.tenant_id = v_tenant
      left join public.custom_roles cr on cr.id = ur.custom_role_id
     where exists (select 1 from public.user_tenants ut where ut.user_id = u.id and ut.tenant_id = v_tenant)
        or ur.user_id is not null
     order by u.created_at desc;
end
$function$
;

revoke all on function public.admin_users_overview() from public, anon, authenticated, service_role;
grant execute on function public.admin_users_overview() to authenticated, service_role;

-- public.atomic_customer_balance_update(_customer_id uuid, _amount numeric, _tenant_id uuid)
CREATE OR REPLACE FUNCTION public.atomic_customer_balance_update(_customer_id uuid, _amount numeric, _tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF _tenant_id IS NULL THEN RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501'; END IF;
  IF _amount IS NULL THEN RAISE EXCEPTION 'Amount is required' USING ERRCODE = '22004'; END IF;
  UPDATE public.customers
     SET current_balance = COALESCE(current_balance, 0) - _amount
   WHERE id = _customer_id AND tenant_id = _tenant_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found in tenant' USING ERRCODE = '42501'; END IF;
END $function$
;

revoke all on function public.atomic_customer_balance_update(uuid, numeric, uuid) from public, anon, authenticated, service_role;
grant execute on function public.atomic_customer_balance_update(uuid, numeric, uuid) to service_role;

-- public.create_journal_for_supplier_payment(_payment_id uuid)
CREATE OR REPLACE FUNCTION public.create_journal_for_supplier_payment(_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _pay RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ap_acct uuid;
  _cash_acct uuid;
  _line_no int := 1;
BEGIN
  -- FIX-036: this function posts journals and is executable by any signed-in member.
  -- The edge functions' own check is bypassed by calling the RPC directly, so the
  -- role check lives here. Service-role callers have no auth.uid() and pass.
  IF auth.uid() IS NOT NULL
     AND NOT (public.has_role(auth.uid(), 'admin'::public.app_role)
              OR public.has_role(auth.uid(), 'accountant'::public.app_role)) THEN
    RETURN jsonb_build_object('success', false, 'error', 'forbidden');
  END IF;

  IF EXISTS (SELECT 1 FROM public.journals
             WHERE source_type = 'supplier_payment' AND source_id = _payment_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, supplier_id, amount, payment_method, payment_date, reference_number, created_by
  INTO _pay FROM public.supplier_payments WHERE id = _payment_id;

  IF _pay.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'payment_not_found');
  END IF;
  IF COALESCE(_pay.amount, 0) <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_amount');
  END IF;

  SELECT id INTO _period_id FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _pay.tenant_id AND is_closed = false
    AND _pay.payment_date BETWEEN start_date AND end_date LIMIT 1;
  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _pay.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ap_acct := public.resolve_posting_account(_pay.tenant_id, 'AP');
  _cash_acct := public.resolve_posting_account(_pay.tenant_id,
    CASE WHEN _pay.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END);

  IF _ap_acct IS NULL OR _cash_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('AP', _ap_acct, 'CASH_BANK', _cash_acct));
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted)
  VALUES (_pay.tenant_id, _period_id, _pay.payment_date,
          'دفعة مورد' || COALESCE(' — ' || _pay.reference_number, ''),
          'supplier_payment', _payment_id, _pay.created_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_pay.tenant_id, _journal_id, _ap_acct, _line_no, _pay.amount, 0, 'سداد ذمم مورد');
  _line_no := _line_no + 1;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_pay.tenant_id, _journal_id, _cash_acct, _line_no, 0, _pay.amount,
          CASE WHEN _pay.payment_method = 'cash' THEN 'نقدية' ELSE 'بنك' END);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _pay.amount);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$
;

revoke all on function public.create_journal_for_supplier_payment(uuid) from public, anon, authenticated, service_role;
grant execute on function public.create_journal_for_supplier_payment(uuid) to service_role;

-- public.effective_permission_item(_user_id uuid, _item_key text)
CREATE OR REPLACE FUNCTION public.effective_permission_item(_user_id uuid, _item_key text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_user_allowed boolean;
  v_role uuid;
  v_role_allowed boolean;
begin
  -- an admin can never be blocked, whatever overrides exist
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select allowed into v_user_allowed
    from public.user_permission_items
   where user_id = _user_id and item_key = _item_key and tenant_id = v_tenant
   limit 1;

  if v_user_allowed is not null then
    return v_user_allowed;
  end if;

  select custom_role_id into v_role
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  select allowed into v_role_allowed
    from public.role_permission_items
   where role_id = v_role and item_key = _item_key
   limit 1;

  return coalesce(v_role_allowed, false);
end
$function$
;

revoke all on function public.effective_permission_item(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.effective_permission_item(uuid, text) to authenticated;

-- public.check_permission_item(_item_key text)
CREATE OR REPLACE FUNCTION public.check_permission_item(_item_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select public.effective_permission_item(auth.uid(), _item_key);
$function$
;

revoke all on function public.check_permission_item(text) from public, anon, authenticated, service_role;
grant execute on function public.check_permission_item(text) to authenticated;

-- public.enforce_invoice_item_permissions()
CREATE OR REPLACE FUNCTION public.enforce_invoice_item_permissions()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if tg_op = 'UPDATE' then
    if new.unit_price is distinct from old.unit_price
       and not public.check_permission_item('invoices.change_price') then
      raise exception 'غير مصرح: تغيير سعر البند يحتاج صلاحية «تغيير السعر»';
    end if;
    if new.discount_percentage is distinct from old.discount_percentage
       and not public.check_permission_item('invoices.apply_discount') then
      raise exception 'غير مصرح: تطبيق خصم يحتاج صلاحية «تطبيق خصم»';
    end if;
  end if;
  return new;
end
$function$
;

revoke all on function public.enforce_invoice_item_permissions() from public, anon, authenticated, service_role;
grant execute on function public.enforce_invoice_item_permissions() to authenticated;

-- public.enforce_invoice_permissions()
CREATE OR REPLACE FUNCTION public.enforce_invoice_permissions()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.discount_amount is distinct from old.discount_amount
     and not public.check_permission_item('invoices.apply_discount') then
    raise exception 'غير مصرح: تغيير الخصم يحتاج صلاحية «تطبيق خصم»';
  end if;
  return new;
end
$function$
;

revoke all on function public.enforce_invoice_permissions() from public, anon, authenticated, service_role;
grant execute on function public.enforce_invoice_permissions() to authenticated;

-- public.save_user_permission_changes(_user_id uuid, _sections jsonb, _items jsonb)
CREATE OR REPLACE FUNCTION public.save_user_permission_changes(_user_id uuid, _sections jsonb DEFAULT '{}'::jsonb, _items jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor    uuid := auth.uid();
  v_tenant   uuid;
  c_sections constant text[] := array['dashboard','customers','quotations','sales_orders','invoices',
                                      'products','inventory','purchase_orders','suppliers','payments',
                                      'accounting','expenses','treasury','employees','attendance',
                                      'tasks','reports','settings'];
  c_actions  constant text[] := array['view','create','edit','delete'];
  c_max      constant int := 200;
  v_sec      text;
  v_flags    jsonb;
  v_act      text;
  v_val      jsonb;
  v_key      text;
  v_total    int;
  v_done     int := 0;
  v_found    boolean;
  v_old      public.user_permission_overrides%rowtype;
  v_new      public.user_permission_overrides%rowtype;
  v_iold     public.user_permission_items%rowtype;
  v_inew     public.user_permission_items%rowtype;
  v_view     boolean;
  v_create   boolean;
  v_edit     boolean;
  v_delete   boolean;
  v_changed  text[];
begin
  if v_actor is null or not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;

  -- wrong-user guard: the target must belong to the caller's company
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if public.has_role(_user_id, 'admin'::public.app_role) then
    raise exception 'TARGET_IS_ADMIN' using errcode = '22023';
  end if;

  if _sections is null or jsonb_typeof(_sections) <> 'object'
     or _items is null or jsonb_typeof(_items) <> 'object' then
    raise exception 'invalid payload shape' using errcode = '22023';
  end if;

  -- bound the work of one call: sections count their flags, items count one each
  select coalesce(sum(case when jsonb_typeof(value) = 'object' then (select count(*) from jsonb_object_keys(value)) else 1 end), 0)
    into v_total from jsonb_each(_sections);
  v_total := v_total + (select count(*) from jsonb_object_keys(_items));
  if v_total > c_max then
    raise exception 'TOO_MANY_CHANGES' using errcode = '54000';
  end if;

  -- one writer at a time per (tenant, user)
  perform pg_advisory_xact_lock(hashtextextended(v_tenant::text || ':' || _user_id::text, 0));

  -- 1) section overrides
  for v_sec, v_flags in select key, value from jsonb_each(_sections) loop
    if not (v_sec = any (c_sections)) then
      raise exception 'unknown section %', v_sec using errcode = '22023';
    end if;
    if jsonb_typeof(v_flags) <> 'object' then
      raise exception 'invalid flags for %', v_sec using errcode = '22023';
    end if;
    for v_act, v_val in select key, value from jsonb_each(v_flags) loop
      if not (v_act = any (c_actions)) or jsonb_typeof(v_val) not in ('boolean', 'null') then
        raise exception 'invalid flag %.%', v_sec, v_act using errcode = '22023';
      end if;
    end loop;

    select * into v_old from public.user_permission_overrides
     where tenant_id = v_tenant and user_id = _user_id and section = v_sec for update;
    v_found := found;

    v_view   := case when v_flags ? 'view'   then (v_flags->>'view')::boolean   else v_old.can_view   end;
    v_create := case when v_flags ? 'create' then (v_flags->>'create')::boolean else v_old.can_create end;
    v_edit   := case when v_flags ? 'edit'   then (v_flags->>'edit')::boolean   else v_old.can_edit   end;
    v_delete := case when v_flags ? 'delete' then (v_flags->>'delete')::boolean else v_old.can_delete end;

    v_changed := array[]::text[];
    if v_view   is distinct from v_old.can_view   then v_changed := v_changed || 'can_view'::text;   end if;
    if v_create is distinct from v_old.can_create then v_changed := v_changed || 'can_create'::text; end if;
    if v_edit   is distinct from v_old.can_edit   then v_changed := v_changed || 'can_edit'::text;   end if;
    if v_delete is distinct from v_old.can_delete then v_changed := v_changed || 'can_delete'::text; end if;
    continue when cardinality(v_changed) = 0;

    -- all four flags cleared: remove the empty override row instead of keeping it
    if v_view is null and v_create is null and v_edit is null and v_delete is null then
      delete from public.user_permission_overrides where id = v_old.id;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_overrides', (to_jsonb(v_old)->>'id')::uuid,
              'DELETE', to_jsonb(v_old), null, '{}'::text[]);
      v_done := v_done + 1;
      continue;
    end if;

    insert into public.user_permission_overrides
      (tenant_id, user_id, section, can_view, can_create, can_edit, can_delete, created_by, updated_at)
    values (v_tenant, _user_id, v_sec, v_view, v_create, v_edit, v_delete, v_actor, now())
    on conflict (tenant_id, user_id, section) do update
      set can_view = excluded.can_view, can_create = excluded.can_create,
          can_edit = excluded.can_edit, can_delete = excluded.can_delete, updated_at = now()
    returning * into v_new;

    insert into public.audit_trail
      (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_permission_overrides', (to_jsonb(v_new)->>'id')::uuid,
            case when v_found then 'UPDATE' else 'INSERT' end,
            case when v_found then to_jsonb(v_old) end, to_jsonb(v_new),
            case when v_found then v_changed else '{}'::text[] end);
    v_done := v_done + 1;
  end loop;

  -- 2) catalog items (print, export, approve, sensitive ...)
  for v_key, v_val in select key, value from jsonb_each(_items) loop
    if jsonb_typeof(v_val) not in ('boolean', 'null')
       or not exists (select 1 from public.permission_catalog pc where pc.key = v_key) then
      raise exception 'invalid item %', v_key using errcode = '22023';
    end if;

    select * into v_iold from public.user_permission_items
     where tenant_id = v_tenant and user_id = _user_id and item_key = v_key for update;
    v_found := found;

    if jsonb_typeof(v_val) = 'null' then
      continue when not v_found;
      delete from public.user_permission_items where id = v_iold.id;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_items', (to_jsonb(v_iold)->>'id')::uuid, 'DELETE', to_jsonb(v_iold), null, '{}'::text[]);
      v_done := v_done + 1;
    else
      continue when v_found and v_iold.allowed = (v_val::text)::boolean;
      insert into public.user_permission_items (tenant_id, user_id, item_key, allowed, created_by, updated_at)
      values (v_tenant, _user_id, v_key, (v_val::text)::boolean, v_actor, now())
      on conflict (tenant_id, user_id, item_key) do update
        set allowed = excluded.allowed, updated_at = now()
      returning * into v_inew;
      insert into public.audit_trail
        (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_permission_items', (to_jsonb(v_inew)->>'id')::uuid,
              case when v_found then 'UPDATE' else 'INSERT' end,
              case when v_found then to_jsonb(v_iold) end, to_jsonb(v_inew),
              case when not v_found then '{}'::text[] else array['allowed'] end);
      v_done := v_done + 1;
    end if;
  end loop;

  if v_done > 0 then
    delete from public.permission_matrix_cache where user_id = _user_id and tenant_id = v_tenant;
  end if;

  return jsonb_build_object('ok', true, 'changed', v_done);
end
$function$
;

revoke all on function public.save_user_permission_changes(uuid, jsonb, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_user_permission_changes(uuid, jsonb, jsonb) to service_role, authenticated;

-- public.sync_fiscal_period_status()
CREATE OR REPLACE FUNCTION public.sync_fiscal_period_status()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.status := CASE WHEN NEW.is_closed THEN 'closed' ELSE 'open' END;
  ELSE
    IF NEW.status IS DISTINCT FROM OLD.status AND NEW.is_closed IS NOT DISTINCT FROM OLD.is_closed THEN
      NEW.is_closed := (NEW.status = 'closed');
    ELSE
      NEW.status := CASE WHEN NEW.is_closed THEN 'closed' ELSE 'open' END;
    END IF;
  END IF;
  RETURN NEW;
END $function$
;

revoke all on function public.sync_fiscal_period_status() from public, anon, authenticated, service_role;
grant execute on function public.sync_fiscal_period_status() to authenticated;

-- public.trg_journal_entries_balance()
CREATE OR REPLACE FUNCTION public.trg_journal_entries_balance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    PERFORM public.recalc_account_balance(OLD.account_id);
  END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN
    PERFORM public.recalc_account_balance(NEW.account_id);
  END IF;
  RETURN NULL;
END
$function$
;

revoke all on function public.trg_journal_entries_balance() from public, anon, authenticated, service_role;
grant execute on function public.trg_journal_entries_balance() to authenticated;

-- public.trg_journal_posted_balance()
CREATE OR REPLACE FUNCTION public.trg_journal_posted_balance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r record;
BEGIN
  IF NEW.is_posted IS DISTINCT FROM OLD.is_posted THEN
    FOR r IN SELECT DISTINCT account_id FROM public.journal_entries WHERE journal_id = NEW.id LOOP
      PERFORM public.recalc_account_balance(r.account_id);
    END LOOP;
  END IF;
  RETURN NULL;
END
$function$
;

revoke all on function public.trg_journal_posted_balance() from public, anon, authenticated, service_role;
grant execute on function public.trg_journal_posted_balance() to authenticated;

-- ---------------------------------------------------------------------------
-- triggers
-- ---------------------------------------------------------------------------
drop trigger if exists trg_sync_fiscal_period_status on public.fiscal_periods;
create trigger trg_sync_fiscal_period_status before insert or update on public.fiscal_periods
  for each row execute function public.sync_fiscal_period_status();

drop trigger if exists trg_journal_entries_balance on public.journal_entries;
create trigger trg_journal_entries_balance after insert or delete or update on public.journal_entries
  for each row execute function public.trg_journal_entries_balance();

drop trigger if exists trg_journal_posted_balance on public.journals;
create trigger trg_journal_posted_balance after update of is_posted on public.journals
  for each row execute function public.trg_journal_posted_balance();

drop trigger if exists trg_enforce_invoice_permissions on public.invoices;
create trigger trg_enforce_invoice_permissions before update on public.invoices
  for each row execute function public.enforce_invoice_permissions();

drop trigger if exists trg_enforce_invoice_item_permissions on public.invoice_items;
create trigger trg_enforce_invoice_item_permissions before update on public.invoice_items
  for each row execute function public.enforce_invoice_item_permissions();

do $$
declare t text;
begin
  foreach t in array array['delivery_notes','goods_receipts','invoices','purchase_invoices',
                           'purchase_orders','quotations','quotes','sales_orders'] loop
    execute format('drop trigger if exists trg_state_log_parent on public.%I', t);
    execute format('create trigger trg_state_log_parent after insert or delete or update on public.%I for each row execute function private.state_log_trg()', t);
  end loop;
end $$;
