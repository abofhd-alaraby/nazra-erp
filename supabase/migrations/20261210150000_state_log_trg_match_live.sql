-- 20261210150000_state_log_trg_match_live.sql · sha256(lines 2..N) = 1c7117d36d42c7eeddcea233099116be7fd0797481ee0599be180a34aadbd8f0
-- Makes private.state_log_trg match the live definition: SECURITY DEFINER with a
-- pinned search_path, body identical to live except RAISE WARNING -> RAISE LOG so
-- a failure shows up in the server log instead of only on the client. Adds an
-- install-time probe that aborts the migration when the trigger silently writes
-- nothing to private.state_log. The trigger stays non-blocking (log-only).

CREATE OR REPLACE FUNCTION private.state_log_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = pg_catalog, public, pg_temp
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
    RAISE LOG 'state_log_trg failed (ignored, log-only): %', SQLERRM;
  END;
  RETURN NULL;
END $function$;

-- Install-time check: a trial write through the trigger must produce a row in
-- private.state_log. Runs as `authenticated` inside the statement's own
-- transaction, cleans up after itself, and aborts the migration otherwise.
do $state_log_probe$
declare
  v_n integer;
begin
  create table if not exists public._state_log_probe (
    id uuid primary key,
    tenant_id uuid,
    status text,
    payment_status text,
    paid_amount numeric,
    created_by uuid
  );
  grant select, update on public._state_log_probe to authenticated;
  insert into public._state_log_probe (id, status)
  values ('00000000-0000-4000-8000-0000000000aa', 'draft')
  on conflict (id) do nothing;
  create trigger _state_log_probe_trg
    after update on public._state_log_probe
    for each row execute function private.state_log_trg();

  execute 'set local role authenticated';
  update public._state_log_probe set status = 'approved'
   where id = '00000000-0000-4000-8000-0000000000aa';
  execute 'reset role';

  select count(*) into v_n from private.state_log where tbl = '_state_log_probe';
  if v_n = 0 then
    raise exception 'STATE_LOG_TRIGGER_SILENT: الكتابة التجريبية عبر private.state_log_trg ما انتجتش صف في private.state_log — سجل التدقيق بيضيع بصمت'
      using errcode = 'raise_exception',
            hint = 'راجع صلاحيات المنفّذ على سكيما auth وعلى private.state_log_write';
  end if;

  delete from private.state_log where tbl = '_state_log_probe';
  drop trigger if exists _state_log_probe_trg on public._state_log_probe;
  drop table if exists public._state_log_probe;
end
$state_log_probe$;
