-- =============================================
-- Functions whose repo body differed from the published database
--
-- Baseline (measured 2026-12-27, Africa/Cairo):
--   published database  duturldz… · schemas public/private/v20_preflight_schema
--                       264 functions · 307 triggers
--   repo main 36ba1087  built from scratch (bootstrap + 281 migrations in filename order)
--                       233 functions · 309 triggers
--   set difference      35 functions live-only · 4 functions repo-only · 16 bodies differ
--
-- Method: every definition below is pg_get_functiondef() read from the published catalog,
--   copied verbatim. The fingerprint on each entry is sha256 of the body with whitespace runs
--   collapsed to one space and trimmed (the body = the text between the outer $function$ marks),
--   so it can be recomputed from this file alone and compared with the catalog.
--   Grants are copied from the live ACL: REVOKE ALL from PUBLIC/anon/authenticated/service_role/
--   nazra_retention first, then GRANT to exactly the roles that hold it live. A bare CREATE would
--   leave PUBLIC EXECUTE on every one of these functions.
--
-- NOT APPLIED to the published database — it already carries all of them. This file exists so a
--   build from scratch reproduces the published database instead of a smaller one.
-- =============================================


-- Every entry below replaces a body that was in the repo with the body the published database
-- runs today. The repo body each one replaces is named in its header line with its own
-- fingerprint, so the difference is auditable rather than a silent overwrite.

-- One function is deliberately NOT in this file:
--   public.save_role_section_permissions — the repo body is the stricter one (it refuses a
--     section name outside the 18 the screen carries, and refuses a non-object _changes);
--     the published body has no such guard. Applying the repo body to the published database
--     is a behaviour change that needs its own review, so the repo keeps the guard.
-- The account-setup function IS in this file, with the published body: the repo body it
--   replaces names a type the database does not have, so that body fails at run time in every
--   environment. Adopting the published body removes the defect from the build; the defect
--   itself is recorded in docs/measurement/repo-live-sync-2026-12-27.md.

BEGIN;

-- private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
-- sha256(body, normalized) = 342d266a3210cb8fed9337dfcfc1a749f049c2f3b1c243ed17864ccb214fa5e5   (published)
-- repo body it replaces: sha256 = 081f237622f682cb2c844161d2a83b30a6af3408ca6c414e7f71e68aa2d3ffd0
CREATE OR REPLACE FUNCTION private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$

DECLARE
  v_caller uuid := auth.uid();
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RAISE EXCEPTION 'DOC_STATE_UNKNOWN_PARENT_TABLE: %', _parent USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT status::text, tenant_id FROM public.%I WHERE id = $1', _parent)
    INTO _status, _tenant USING _id;
  IF _status IS NULL THEN
    RAISE EXCEPTION 'DOC_STATE_PARENT_NOT_FOUND: % %', _parent, _id USING ERRCODE = '23503';
  END IF;
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة
  IF v_caller IS NOT NULL
     AND _tenant IS NOT NULL
     AND _tenant IS DISTINCT FROM public.get_current_tenant()
     AND NOT public.is_platform_admin(v_caller) THEN
    RAISE EXCEPTION 'DOC_STATE_TENANT_FORBIDDEN: المستند % مش تابع لشركة المنادي', _id
      USING ERRCODE = '42501';
  END IF;
END 
$function$;

-- private.state_log_trg()
-- sha256(body, normalized) = 956e995b7896e8b6e55ed145556081c1b725be678a99f948b837bb6d591d27a3   (published)
-- repo body it replaces: sha256 = 37b561a40423de8a6c1cdb647536cc663e5843113862e14de78c1a45ff503a72
CREATE OR REPLACE FUNCTION private.state_log_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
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
      auth.uid(), coalesce(nullif(current_setting('role', true), 'none'), current_user)::text, COALESCE(NULLIF(current_setting('request.jwt.claim.role', true),''), NULLIF(current_setting('request.jwt.claims', true),'')::jsonb->>'role'), _writer, _locked, _verdict);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'state_log_trg failed (ignored, log-only): %', SQLERRM;
  END;
  RETURN NULL;
END $function$;

-- public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
-- sha256(body, normalized) = 5330b89d80573bf879cb2c2cd92488e86fbf3c84d495fa8cbfb0829a27526725   (published)
-- repo body it replaces: sha256 = f5e8a44cfb135eb7bcac1c4b275e144a06c436efb83ec12b0a849ceccc4a486c
CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _role_amount numeric;
  _override_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then
    return false;
  end if;

  _tenant := public.get_current_tenant();

  -- The tenant is not guessable. Before this, a call that arrived with no tenant fell through the
  -- tenant filter on every read below and took whichever row for this user came back first, which
  -- could be another tenant's row (measured: with only another tenant's override present, a 2500
  -- call against that 2000 row returned false; with no row at all it returned true). A caller with
  -- no tenant now gets an explicit refusal, and the reads below are bound to the tenant.
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; the 4-argument variant takes the tenant explicitly',
      _user_id using errcode = '22023';
  end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  -- An unknown metric name is a refusal, not a pass. Until 2026-12-08 this returned true, so a
  -- caller that mistyped the name was told "no limit" instead of getting an error.
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  -- a stopped user passes nothing above zero, whatever the three ceilings say
  if _o_susp is not null then
    return _value <= 0;
  end if;

  -- the role's ceiling, read first; an override, when set, wins over it either way
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc
  limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'invoice'  then max_invoice_amount
        when 'credit'   then max_credit_limit
        when 'discount' then max_discount_percentage
      end
    into _role_amount
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    else _o_disc
  end;
  _max_amount := public.ulim_effective(_override_amount, _role_amount);
  if _max_amount is null then
    return true;                 -- neither side sets a ceiling
  end if;
  return _value <= _max_amount;  -- 0 means nothing above zero passes
end;
$function$;

-- public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
-- sha256(body, normalized) = 37a6d1e3dab2b0b3284ea620124cb3355d7b1f308e747a47e5585a4c4a4d4e8e   (published)
-- repo body it replaces: sha256 = 05312da092b7e6274c113874c0e9986ac7ff576517988083dcd5f72332e22474
CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _override_amount numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
  _norm text;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  -- The tenant is bound to the caller before the user is. Without this line a signed-in user can
  -- pass any tenant that is not theirs: every lookup below filters on it, every lookup misses, no
  -- ceiling is found, and the function returns true. The comparison is against the caller's own
  -- tenant, so it holds for admins too -- an admin may act on another user, never another tenant.
  -- What a null _tenant does, measured on this comparison rather than described from memory
  -- (IS DISTINCT FROM is false only when both sides are null or both are equal):
  --   caller has a tenant, _tenant null  -> guard fires: PERMISSION_DENIED
  --   caller has a tenant, _tenant other -> guard fires: PERMISSION_DENIED
  --   caller has no tenant, _tenant null -> the guard does NOT fire, because null is not distinct
  --     from null. The call goes on to the next check and, for the caller's own id or an admin,
  --     reaches "if _user_id is null or _tenant is null then return false" and returns false.
  -- get_current_tenant() returns null exactly when auth.uid() is null or the caller has no default
  -- row in public.user_tenants. So a null tenant sent by a caller who has one is refused, and a null
  -- tenant sent by a caller who has none answers false. Neither case reads as "allow".
  elsif _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end
    into _role_value
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;               -- neither side sets a ceiling
  end if;
  return _amount <= _max_value;
end;
$function$;

-- public.create_journal_for_delivery_note(_delivery_id uuid)
-- sha256(body, normalized) = 49c7198bb30324f30ff152c32d7be0b47b9516fd0bc24d527fe423b7f1a1976e   (published)
-- repo body it replaces: sha256 = 1bd797d53178066c93855ff5fe93b10c384f6c100ca4188ade48410af341bd5c
CREATE OR REPLACE FUNCTION public.create_journal_for_delivery_note(_delivery_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT dn.tenant_id INTO v_doc_tenant
      FROM public.delivery_notes dn
     WHERE dn.id = _delivery_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: delivery_note % مش تابع لشركة المنادي', _delivery_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'delivery_note' AND source_id = _delivery_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, delivery_number, delivery_date, posted_by, status
  INTO _dn FROM public.delivery_notes WHERE id = _delivery_id;
  IF _dn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_found');
  END IF;
  IF _dn.status <> 'delivered' THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_posted');
  END IF;

  SELECT COALESCE(SUM(dni.delivered_qty * COALESCE(p.cost_price, 0)), 0)::numeric(18,2)
  INTO _total_cost
  FROM public.delivery_note_items dni
  LEFT JOIN public.products p ON p.id = dni.product_id
  WHERE dni.delivery_id = _delivery_id;

  IF _total_cost <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_cost_delivery');
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _dn.tenant_id
     AND _dn.delivery_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_dn.tenant_id, _period_id, _dn.delivery_date,
          'تسليم بضاعة: ' || _dn.delivery_number,
          'delivery_note', _delivery_id, _dn.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS — ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out — ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

-- public.create_journal_for_goods_receipt(_receipt_id uuid)
-- sha256(body, normalized) = 28996d031ece040e0da6855d5a3520071179f421650730c7e273a772f12ac844   (published)
-- repo body it replaces: sha256 = 4eda3c567a115db1e6168a6c0c105340771326b1bbc9e5eaf5d5a2096388d460
CREATE OR REPLACE FUNCTION public.create_journal_for_goods_receipt(_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.goods_receipts gr
     WHERE gr.id = _receipt_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: goods_receipt % مش تابع لشركة المنادي', _receipt_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'goods_receipt' AND source_id = _receipt_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, receipt_number, received_date, posted_by
  INTO _gr FROM public.goods_receipts WHERE id = _receipt_id AND status = 'posted';
  IF _gr.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'receipt_not_posted');
  END IF;

  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
  INTO _total FROM public.goods_receipt_items WHERE receipt_id = _receipt_id;

  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_value_receipt');
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _gr.tenant_id
     AND _gr.received_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_gr.tenant_id, _period_id, _gr.received_date,
          'استلام بضاعة: ' || _gr.receipt_number,
          'goods_receipt', _receipt_id, _gr.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in — ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing — ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

-- public.ensure_credit_note_posting_accounts()
-- sha256(body, normalized) = 1075c482933661d495fcdaa22cf535298a9f9d6d00fd7a33330c24aaff43e3d5   (published)
-- repo body it replaces: sha256 = b17695849efa3ddafce7457e708f72ab359126e487344f4f6e4bc6e6528b911a
CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

-- public.ensure_logistics_posting_accounts()
-- sha256(body, normalized) = 553f8f64c4c68bb70bd3ed07a03c23ec4055d4f4ff9959f636bca12115ed1e82   (published)
-- repo body it replaces: sha256 = 2cd6ab9f3c4c225e32c876323f4188ab79769a73560c968433eb2f864c42af73
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',             '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;

-- public.get_user_limits(_user_id uuid)
-- sha256(body, normalized) = a62ed5a7edd5179184f90e7acc26134cb4ade2f102645d5b0d7feb389f5057d7   (published)
-- repo body it replaces: sha256 = 00c51e825ce0bdab2765a10d0f518aa100346ffdf9058cd584c2b40492100ef6
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_suspended timestamptz;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- Guard, explicit and in this order:
  --   (a) server path: the request carries the service role -> the caller picks the target user;
  --   (b) no session at all -> AUTH_REQUIRED, refused outright (not "anonymous, so allow");
  --   (c) signed-in caller -> admin only, and the tenant must be known.
  -- A ceiling read takes a user id, so it is an admin read: a normal account cannot ask for
  -- anyone's ceilings, its own included. A user's own row stays reachable through the table's
  -- RLS policy (ulo_select_self_or_admin) if a "my ceilings" view is ever built.
  -- current_user is NOT usable for (a): inside a security definer function it is the function
  -- owner, not the caller, so the check would always answer "owner".
  if public.ulim_is_service_call() then
    v_tenant := public.get_current_tenant();
  else
    if v_actor is null then
      raise exception 'AUTH_REQUIRED' using errcode = '42501';
    end if;
    if not public.has_role(v_actor, 'admin'::public.app_role) then
      raise exception 'PERMISSION_DENIED' using errcode = '42501';
    end if;
    v_tenant := public.get_current_tenant();
    if v_tenant is null then
      raise exception 'NO_TENANT' using errcode = '42501';
    end if;
  end if;

  -- No tenant, no answer. A call with no user identity (a service-key call with no subject) has no
  -- tenant to read against, and the filter on the three reads below used to be dropped for it, so it
  -- returned whichever row for this user came back first -- possibly another tenant's (measured: a
  -- service call read 100, the other tenant's row, while the row that applied was 2000). Refused.
  if v_tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; a server call has to carry the user identity it reads for',
      _user_id using errcode = '22023';
  end if;

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = v_tenant
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and tenant_id = v_tenant
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into v_o_inv, v_o_cred, v_o_disc, v_suspended
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = v_tenant
  limit 1;
  -- a kept-but-cleared row (all three NULL) is not an override
  v_has := found and (v_o_inv is not null or v_o_cred is not null or v_o_disc is not null);

  -- the same function the checker uses, so what is shown is what is enforced
  v_eff_inv  := public.ulim_effective(v_o_inv,  v_role_inv);
  v_eff_cred := public.ulim_effective(v_o_cred, v_role_cred);
  v_eff_disc := public.ulim_effective(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'suspended', v_suspended is not null,
    -- blocked is the effective ceiling being 0, from either side: an override of 0 and a role
    -- ceiling of 0 both block every value above zero
    -- to check_financial_limit, and a kept-but-cleared row inherits (state 'limited'/'unlimited',
    -- never 'blocked').
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,
                                  'state', public.ulim_state(v_o_inv,  v_role_inv),
                                  'blocked', public.ulim_state(v_o_inv,  v_role_inv) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_inv,  v_role_inv) = 'unlimited'),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred,
                                  'state', public.ulim_state(v_o_cred, v_role_cred),
                                  'blocked', public.ulim_state(v_o_cred, v_role_cred) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_cred, v_role_cred) = 'unlimited'),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc,
                                  'state', public.ulim_state(v_o_disc, v_role_disc),
                                  'blocked', public.ulim_state(v_o_disc, v_role_disc) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_disc, v_role_disc) = 'unlimited')
  );
end;
$function$;

-- public.is_tenant_member(_user_id uuid, _tenant_id uuid)
-- sha256(body, normalized) = 77edb9a12f5da15fbe461715df529abee235871705de69cf71178384a3bba663   (published)
-- repo body it replaces: sha256 = 7c30c7ab844df77476739609b675c9ed166a3b4d5d0d38d245a83312a2a83a4a
CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare
      v_caller uuid := auth.uid();
    begin
      if v_caller is not null
         and _user_id is distinct from v_caller
         and _tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(v_caller) then
        raise exception 'TENANT_MEMBERSHIP_QUERY_FORBIDDEN: الاستعلام عن عضوية مستخدم في شركة تانية'
          using errcode = '42501';
      end if;

      return exists (
        select 1 from public.user_tenants
        where user_id = _user_id and tenant_id = _tenant_id
      );
    end;
    $function$;

-- public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
-- sha256(body, normalized) = f3e1e22dff81aa6f3b51054839382c84bdc8ec6d3c335aaef79d4cb0df1d5740   (published)
-- repo body it replaces: sha256 = 8f3e1a1a197422b912470f3e72ac354c0e6dfdbc703aca9dc22a5f4c57a667ae
CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_rows int := 0;
  v_cc uuid; v_pr uuid; v_dp uuid;
  v_doc_table text; v_doc_tenant uuid; v_doc_rows int;
  v_constraint text;
BEGIN
  PERFORM set_config('app.writer', 'post_document_atomic', true);
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  IF p_source_type IS NULL OR p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_INVALID: مصدر المستند ناقص (type=%, id=%)', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  END IF;

  -- GAP 3 (company match): the document itself must belong to the company being posted into.
  -- p_context->>'tenant_id' is caller-supplied, so it proves nothing about the document.
  v_doc_table := CASE p_source_type
                   WHEN 'invoice' THEN 'invoices'
                   WHEN 'expense' THEN 'expenses'
                   WHEN 'payment' THEN 'payments'
                 END;
  IF v_doc_table IS NULL THEN
    RAISE EXCEPTION 'SOURCE_UNMAPPED: نوع المستند % مالوش جدول معروف — الترحيل مرفوض بدل ما يترحّل بلا تحقق شركة', p_source_type
      USING ERRCODE = 'check_violation';
  END IF;
  -- ثلاث حالات مختلفة، وكل واحدة ليها رسالة وERRCODE مختلف:
  --   (أ) مفيش صف خالص            → SOURCE_NOT_FOUND
  --   (ب) صف موجود وtenant_id NULL → SOURCE_TENANT_NULL (مستند بلا شركة — عيب بيانات،
  --       مش مستند مش موجود، ومينفعش يترحّل في شركة عشوائية)
  --   (ج) صف موجود لشركة تانية     → TENANT_MISMATCH
  EXECUTE format('SELECT tenant_id FROM public.%I WHERE id = $1', v_doc_table)
     INTO v_doc_tenant USING p_source_id;
  GET DIAGNOSTICS v_doc_rows = ROW_COUNT;   -- أدق من FOUND مع EXECUTE
  IF v_doc_rows = 0 THEN
    RAISE EXCEPTION 'SOURCE_NOT_FOUND: المستند % (%) مش موجود', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS NULL THEN
    RAISE EXCEPTION 'SOURCE_TENANT_NULL: المستند % (%) موجود بلا شركة (tenant_id = NULL) — حالة مش واردة على المخطط الحالي (tenant_id NOT NULL في invoices/expenses/payments)؛ بتظهر بس لو القيد اتشال', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: المستند بتاع شركة تانية (%) — الترحيل في الشركة % مرفوض', v_doc_tenant, v_tenant
      USING ERRCODE = '42501';
  END IF;

  -- GAP 2 (idempotency): serialise concurrent postings of the same document, so two sessions
  -- cannot both pass the pre-check below. Released automatically at commit/rollback.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_tenant::text || '|' || p_source_type || '|' || p_source_id::text, 0));

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open' AND is_closed IS NOT TRUE   -- الشرطين مع بعض: status وis_closed (فيه trigger بيزامنهم)
   ORDER BY start_date DESC LIMIT 1
     FOR SHARE;   -- GAP 1: hold the period row until commit, so a concurrent close waits for us
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      IF v_line->>'amount' IS NULL THEN
        RAISE EXCEPTION 'AMOUNT_MISSING: سطر من غير مبلغ — لا يُرحَّل مستند بسطر ناقص'
          USING ERRCODE = 'check_violation';
      END IF;
      v_amount := round((v_line->>'amount')::numeric, 2);
      IF v_amount < 0 THEN
        RAISE EXCEPTION 'AMOUNT_NEGATIVE: سطر بمبلغ سالب (%) — لا يُرحَّل مستند بمبلغ سالب', v_amount
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_amount = 0 THEN CONTINUE; END IF;

      v_side := lower(v_line->>'side');
      IF v_side IS NULL OR v_side NOT IN ('debit','credit') THEN
        RAISE EXCEPTION 'SIDE_INVALID: سطر بجهة غير debit/credit (%) — لا يُرحَّل مستند بجهة غير معروفة', COALESCE(v_side,'NULL')
          USING ERRCODE = 'check_violation';
      END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );
      v_rows := v_rows + 1;

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF v_rows = 0 THEN
      RAISE EXCEPTION 'EMPTY_JOURNAL: قيد بلا سطور — لا يُرحَّل مستند بلا مبلغ'
        USING ERRCODE = 'check_violation';
    END IF;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION
    WHEN unique_violation THEN
      -- GAP 2 belt and braces: if the log row was inserted by another session between our
      -- pre-check and our insert, this block is rolled back with our journal and we return
      -- the journal that won, instead of failing the caller.
      -- مقصورة على الفهرس المتوقع uq_dpl_source_event: أي تعارض تاني (زي journal_number)
      -- بيتصعّد زي ما هو، مش بيتحول لنجاح.
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint IS DISTINCT FROM 'uq_dpl_source_event' THEN RAISE; END IF;
      SELECT journal_id INTO v_existing
        FROM public.document_posting_log
       WHERE tenant_id = v_tenant AND document_type = p_source_type
         AND document_id = p_source_id
         AND COALESCE(reason,'') = COALESCE(p_event,'')
         AND status = 'posted'
       LIMIT 1;
      IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;
      RAISE;
    WHEN OTHERS THEN
      PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
      RAISE;
  END;
END;
$function$;

-- public.prevent_posted_payment_mutation()
-- sha256(body, normalized) = a7520a5759086d9feba4b3e1994397d729e847c8ca826b2e2a2fb2b460499d6a   (published)
-- repo body it replaces: sha256 = 0c2ba5e21eca6091ae8433d9ba4f1013353137bffc944a5060183af351cb7506
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- public.purge_old_audit_records()
-- sha256(body, normalized) = 9845fc57cc54ee5d18f36aba827e80b971d7297a76f7f10033b533086d15f434   (published)
-- repo body it replaces: sha256 = c1f4cd8da46f3f80aec8d3d27d5b5ef5e307dedde10d1394f9fe103122e80744
CREATE OR REPLACE FUNCTION public.purge_old_audit_records()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '365 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
-- sha256(body, normalized) = 7ea808be9a6b56899b18278b0bfc9b5761e95a93240f91cc56f42196ac02b7d5   (published)
-- repo body it replaces: sha256 = 6a3e81fa154094d5aa1a13547e921ef8eec96744b01e9708692978707e7c10b1
CREATE OR REPLACE FUNCTION public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_id     uuid;
  v_tenant uuid := public.get_current_tenant();
  v_action text := CASE WHEN p_id IS NULL THEN 'create' ELSE 'edit' END;
  v_stored_status text;
  v_stored_method payment_method;
  v_status document_status;
  v_method       payment_method;
  v_total        numeric;
  v_customer     uuid;
  v_paid         numeric := 0;
  -- v_pay_status is no longer used: payment_status is not written by this function any more.
  v_has_payments boolean := false;
  v_register     uuid;
  v_reg_count    int;
  v_existing_reg uuid;
  v_payment_id   uuid;
  v_inv_number   text;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text, payment_method INTO v_stored_status, v_stored_method
      FROM public.invoices WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found or access denied'; END IF;
    IF v_stored_status IN ('completed','cancelled') OR private.has_posted_journal('invoice', p_id) THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: invoices % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- a payment locks the method: a cash invoice with a receipt cannot become a deferred one
  IF p_id IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM public.payments WHERE invoice_id = p_id AND tenant_id = v_tenant)
      INTO v_has_payments;
    IF v_has_payments
       AND p_header ? 'payment_method'
       AND NULLIF(p_header->>'payment_method','') IS NOT NULL
       AND (p_header->>'payment_method')::payment_method IS DISTINCT FROM v_stored_method THEN
      RAISE EXCEPTION 'PAYMENT_METHOD_LOCKED: invoice % has payments, the payment method cannot change', p_id
        USING ERRCODE = 'check_violation';
    END IF;
    -- the drawer of a receipt is fixed once it exists
    IF v_has_payments AND p_header ? 'cash_register_id'
       AND NULLIF(p_header->>'cash_register_id','') IS NOT NULL THEN
      SELECT p.cash_register_id INTO v_existing_reg
        FROM public.payments p
       WHERE p.invoice_id = p_id AND p.tenant_id = v_tenant AND p.cash_register_id IS NOT NULL
       LIMIT 1;
      IF v_existing_reg IS NOT NULL
         AND (p_header->>'cash_register_id')::uuid IS DISTINCT FROM v_existing_reg THEN
        RAISE EXCEPTION 'PAYMENT_REGISTER_LOCKED: invoice % already has a receipt in another register', p_id
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  -- header field policy (equal-or-reject; observe phase ignores and logs)
  v_status := CASE WHEN p_header->>'status' IN ('draft','pending') THEN (p_header->>'status')::document_status ELSE NULL END;
  PERFORM private.enforce_field('save_invoice_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','payment_status', p_header->>'payment_status', COALESCE((SELECT payment_status::text FROM public.invoices WHERE id=p_id),'pending'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','paid_amount', p_header->>'paid_amount', COALESCE((SELECT paid_amount::text FROM public.invoices WHERE id=p_id),'0'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','created_by', NULLIF(p_header->>'created_by',''), COALESCE((SELECT created_by::text FROM public.invoices WHERE id=p_id), auth.uid()::text), v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_invoice_with_items', p_header, p_items, v_tenant, p_id);

  IF p_id IS NULL THEN
    v_method   := COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method);
    v_total    := COALESCE((p_header->>'total_amount')::numeric, 0);
    v_customer := (p_header->>'customer_id')::uuid;
    -- cash is collected at the counter: the invoice is created already paid and the
    -- receipt row is written in the same transaction. Full amount only; a partial
    -- cash payment is recorded later from the payments screen.
    IF v_method = 'cash' AND v_total > 0 THEN
      v_paid := v_total;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'draft'::document_status),
      -- payment_status is not written here any more: the column keeps its own default ('pending')
      -- and part 7 of the package recomputes the row right after this INSERT.
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant,
      'draft'
    )
    RETURNING id, invoice_number INTO v_id, v_inv_number;

    IF v_paid > 0 THEN
      -- which drawer took the money: the header may name one, otherwise a company with a
      -- single active register gets it automatically, and more than one is refused
      v_register := NULLIF(p_header->>'cash_register_id','')::uuid;
      IF v_register IS NULL THEN
        SELECT count(*) INTO v_reg_count
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active;
        IF v_reg_count = 0 THEN
          RAISE EXCEPTION 'NO_CASH_REGISTER: مفيش خزنة نشطة لتسجيل التحصيل النقدي'
            USING ERRCODE = 'check_violation';
        ELSIF v_reg_count > 1 THEN
          RAISE EXCEPTION 'CASH_REGISTER_REQUIRED: اختر الخزنة'
            USING ERRCODE = 'check_violation';
        END IF;
        SELECT id INTO v_register
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active LIMIT 1;
      ELSE
        IF NOT EXISTS (SELECT 1 FROM public.cash_registers r
                        WHERE r.id = v_register AND r.tenant_id = v_tenant AND r.is_active) THEN
          RAISE EXCEPTION 'CASH_REGISTER_INVALID: الخزنة غير موجودة أو موقوفة'
            USING ERRCODE = 'check_violation';
        END IF;
      END IF;

      INSERT INTO public.payments (
        invoice_id, customer_id, amount, payment_method, payment_date, notes, created_by, tenant_id, cash_register_id
      ) VALUES (
        v_id, v_customer, v_paid, 'cash'::payment_method, CURRENT_DATE,
        'دفعة تلقائية — فاتورة نقدية', auth.uid(), v_tenant, v_register
      ) RETURNING id INTO v_payment_id;

          END IF;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE(v_status, status),
      payment_method  = COALESCE((p_header->>'payment_method')::payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      -- paid_amount and payment_status are not written here any more: the cash path inserts the
      -- payment row below and trg_sync_invoice_paid_amount recomputes both columns from it.
      due_date        = COALESCE(NULLIF(p_header->>'due_date','')::date, due_date),
      notes           = COALESCE(NULLIF(p_header->>'notes',''), notes),
      updated_at      = now()
    WHERE id = p_id AND tenant_id = v_tenant
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Invoice not found or access denied';
    END IF;

    DELETE FROM public.invoice_items WHERE invoice_id = v_id;
  END IF;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    INSERT INTO public.invoice_items (
      invoice_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    SELECT
      v_id,
      (it->>'product_id')::uuid,
      NULLIF(it->>'variant_id','')::uuid,
      COALESCE((it->>'quantity')::int, 1),
      COALESCE((it->>'unit_price')::numeric, 0),
      COALESCE((it->>'discount_percentage')::numeric, 0),
      COALESCE((it->>'total_price')::numeric, 0),
      NULLIF(it->>'notes',''),
      v_tenant
    FROM jsonb_array_elements(p_items) it;
  END IF;

  -- الترحيل المحاسبي في نفس الترانساكشن: فاتورة بدون قيد مرفوضة.
  -- الحسابات بتتحل من posting_account_map بمفاتيح، مش بأرقام مكتوبة هنا.
  -- التكرار ممنوع: post_document_atomic بيرجع القيد الموجود لنفس (المستأجر، المستند، الحدث).
  IF EXISTS (
    SELECT 1 FROM public.invoices i
     WHERE i.id = v_id
       AND public.is_approved_invoice(i.status, i.approval_status)
  ) THEN
    BEGIN
      PERFORM public.post_document_atomic(
        'invoice.approved',
        'invoice',
        v_id,
        jsonb_build_object(
          'tenant_id', v_tenant,
          'journal_date', (SELECT i.created_at::date FROM public.invoices i WHERE i.id = v_id),
          'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv_number, v_id::text),
          'lines', (
            SELECT jsonb_build_array(
                     jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),    'memo', 'ذمم العملاء — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal,0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),      'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0), 'memo', 'خصم مسموح به — ' || i.invoice_number)
                   )
              FROM public.invoices i WHERE i.id = v_id
          )
        )
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'INVOICE_NOT_POSTED: الفاتورة لم تُحفظ — تعذّر ترحيل القيد المحاسبي. % (%)', SQLERRM, SQLSTATE
        USING ERRCODE = 'check_violation';
    END;
  END IF;

  RETURN v_id;
END $function$;

-- public.save_user_limits(_user_id uuid, _limits jsonb)
-- sha256(body, normalized) = 899aafb5ecc7fb73a14f5308b204448939eba8a337e2412380b0a2d8b23820e4   (published)
-- repo body it replaces: sha256 = f12360374ea5c053015872d98ef8e8beeb52364e2acaf9c6b585efad9ca8203f
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
  v_suspended timestamptz;
begin
  -- Guard: a write must be attributable to a real signed-in admin, because v_actor is what the
  -- audit_trail rows name. No session -> AUTH_REQUIRED. There is deliberately no service-role
  -- write path here: a server job would leave the audit trail with no human actor. If the server
  -- ever needs to write limits, that is a decision to take first, not a silent branch.
  if v_actor is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  -- Serialise two admins saving the same user. Without this, SELECT ... FOR UPDATE locks nothing
  -- when the row does not exist yet: both transactions insert, and the audit row of the one that
  -- loses says INSERT with before = null over a row that was already there. The audit trail is the
  -- deliverable here, so the row has to be true.
  -- The key is the pair, not a constant: the table name as a namespace, then tenant and user, so two
  -- different users never wait on each other and this cannot collide with another feature's lock.
  -- One lock per save, released at commit.
  perform pg_advisory_xact_lock(
    hashtextextended('user_limit_overrides:' || v_tenant::text || ':' || _user_id::text, 0)
  );

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;
  v_suspended  := case when v_existed then v_old.suspended_at end;

  -- Any key outside the four keys this file's contract documents is refused, not skipped. Until
  -- 2026-12-08 the loop below ignored it silently, so a caller that sent 'invoices' or 'creditLimit'
  -- got a success with nothing written for that key. Refusing is the right behaviour: the caller
  -- learns which key it sent instead of getting a silent no-op.
  -- 'suspended' was left out of this list when the rejection was added on 2026-12-08. That was a bug
  -- of ours, not a design: the contract above documents "suspended", the panel sends it, and the
  -- check refused it, so every save carrying the stop switch raised UNKNOWN_LIMIT_KEY before any
  -- write and the suspended branch below could never run. All four documented keys are allowed here
  -- now; every other key is still refused, and the message still names the key that was sent.
  for v_key in select jsonb_object_keys(_limits) loop
    if v_key not in ('invoice', 'credit', 'discount', 'suspended') then
      raise exception 'UNKNOWN_LIMIT_KEY: % (known: invoice, credit, discount, suspended)', v_key using errcode = '22023';
    end if;
  end loop;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  -- the stop switch: one boolean, one write, and the ceilings are never touched by it
  if _limits ? 'suspended' then
    v_val := _limits -> 'suspended';
    if jsonb_typeof(v_val) = 'null' then
      v_suspended := null;
    elsif jsonb_typeof(v_val) = 'boolean' then
      v_suspended := case when (v_val)::text::boolean then coalesce(v_suspended, now()) else null end;
    else
      raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
    end if;
  end if;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    -- No DELETE. All three NULL already means "inherit every ceiling", so clearing is a value
    -- change on the existing row: the three columns go NULL, cleared_at marks when, and the
    -- change is audited as UPDATE with the columns listed. The unique (tenant_id, user_id) key
    -- keeps this at one row per user, so clearing cannot accumulate rows.
    if not v_existed and v_suspended is not null then
      insert into public.user_limit_overrides (tenant_id, user_id, created_by, suspended_at)
      values (v_tenant, _user_id, v_actor, v_suspended)
      on conflict (tenant_id, user_id) do update
         set suspended_at = excluded.suspended_at,
             updated_at = now()
      returning * into v_new;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
    end if;
    if v_existed then
      update public.user_limit_overrides
         set max_invoice_amount = null,
             max_credit_limit = null,
             max_discount_percentage = null,
             cleared_at = now(),
             suspended_at = v_suspended
       where id = v_old.id
       returning * into v_new;
      if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
        insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
        values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
                (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                  where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
      end if;
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc,
           cleared_at = null,
           suspended_at = v_suspended
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    -- Second belt: the advisory lock above already serialises two admins saving the same user, so
    -- this clause should never fire. It stays so that a write arriving from any other path turns
    -- into an update instead of a 23505.
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by, cleared_at, suspended_at)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor, null, v_suspended)
    on conflict (tenant_id, user_id) do update
       set max_invoice_amount = excluded.max_invoice_amount,
           max_credit_limit = excluded.max_credit_limit,
           max_discount_percentage = excluded.max_discount_percentage,
           cleared_at = null,
           suspended_at = excluded.suspended_at,
           updated_at = now()
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

COMMIT;
