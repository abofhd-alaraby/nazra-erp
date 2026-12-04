-- FIX-088 (PENDING, NOT APPLIED): parent-document state trigger, LOG ONLY. It never raises, never changes a row.
-- Purpose: run for a full working day on real payloads, then show private.state_log to the partner BEFORE any rejection is switched on.
-- Tables (the 8 parents): invoices, purchase_invoices, goods_receipts, delivery_notes, sales_orders, purchase_orders, quotations, quotes.
-- Protected columns (those that exist on the table): status, payment_status, paid_amount, created_by, tenant_id, subtotal, total_amount,
--   approval_status, approved_at, approved_by, approval_required, matching_status, posted_at, posted_by, converted_order_id.
-- Verdict written per event (what the future rule WOULD do):
--   allow_flag                 writer flag app.writer is in the allow-list (private.writer_allowlist)
--   would_reject_locked        document is locked (same definition as guard_child_lines: completed / posted journal / posted / delivered / converted ...)
--                              and a protected column changed, or the row is being deleted
--   would_reject_unflagged     a state column (not just totals) changed on an unlocked document without the flag
--   would_reject_insert        a row inserted already past its initial state (status not draft/pending, paid_amount <> 0, payment_status not pending)
--   allow                      only subtotal/total_amount changed on an unlocked document
-- Identity: the trigger is SECURITY INVOKER so current_user is the real caller (user: authenticated, edge function: service_role,
--   definer function: postgres). Only the insert into the log is done by a definer helper. The decision never relies on the postgres exemption.
-- Does not touch the frozen guard family, public._has_posted_journal, trg_prevent_approved_invoice_mutation, trg_enforce_invoice_permissions.
-- AFTER ROW trigger on purpose: it sees the final row and cannot interfere with the existing BEFORE triggers (numbering, tenant default, protect_*).
-- Rollback: DROP TRIGGER trg_state_log_parent ON each table; DROP FUNCTION private.state_log_trg(), private.state_log_write(...); DROP TABLE private.state_log.

CREATE TABLE IF NOT EXISTS private.state_log (
  id bigserial PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  tbl text NOT NULL,
  op text NOT NULL,
  row_id uuid,
  tenant_id uuid,
  changed text[],
  old_vals jsonb,
  new_vals jsonb,
  auth_uid uuid,
  db_user text,
  jwt_role text,
  writer text,
  doc_locked boolean,
  verdict text NOT NULL
);
CREATE INDEX IF NOT EXISTS state_log_at_idx ON private.state_log (at);
REVOKE ALL ON private.state_log FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.writer_allowlist() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $$
  SELECT ARRAY['post_document_atomic','post_purchase_invoice','post_delivery_note','post_goods_receipt',
               'cancel_delivery_note','cancel_goods_receipt','void_invoice','confirm_credit_note','cancel_credit_note',
               'convert_invoice_to_delivery','convert_order_to_invoice','convert_quote_to_order',
               'merge_customers_atomic','reverse_payment_on_delete']::text[]
$$;

REVOKE ALL ON FUNCTION private.writer_allowlist() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.writer_allowlist() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[],
  p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
  INSERT INTO private.state_log(tbl, op, row_id, tenant_id, changed, old_vals, new_vals, auth_uid, db_user, jwt_role, writer, doc_locked, verdict)
  VALUES (p_tbl, p_op, p_row, p_tenant, p_changed, p_old, p_new, p_uid, p_user, p_jwt, p_writer, p_locked, p_verdict);
$$;
REVOKE ALL ON FUNCTION private.state_log_write(text,text,uuid,uuid,text[],jsonb,jsonb,uuid,text,text,text,boolean,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.state_log_write(text,text,uuid,uuid,text[],jsonb,jsonb,uuid,text,text,text,boolean,text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.state_log_trg() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'pg_catalog','public','pg_temp' AS $$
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
      IF _writer = ANY (private.writer_allowlist()) THEN _verdict := 'allow_flag';
      ELSIF COALESCE(_n->>'status','draft') NOT IN ('draft','pending')
         OR COALESCE((_n->>'paid_amount')::numeric,0) <> 0
         OR COALESCE(_n->>'payment_status','pending') <> 'pending' THEN _verdict := 'would_reject_insert';
      ELSE RETURN NULL; END IF;
      _nv := jsonb_build_object('status',_n->'status','payment_status',_n->'payment_status','paid_amount',_n->'paid_amount','created_by',_n->'created_by');
    ELSIF TG_OP = 'DELETE' THEN
      IF _writer = ANY (private.writer_allowlist()) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSE RETURN NULL; END IF;
      _ov := jsonb_build_object('status', _o->'status');
    ELSE
      IF _writer = ANY (private.writer_allowlist()) THEN _verdict := 'allow_flag';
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
END $$;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['invoices','purchase_invoices','goods_receipts','delivery_notes','sales_orders','purchase_orders','quotations','quotes'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_state_log_parent ON public.%I', t);
    EXECUTE format('CREATE TRIGGER trg_state_log_parent AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION private.state_log_trg()', t);
  END LOOP;
END $$;
