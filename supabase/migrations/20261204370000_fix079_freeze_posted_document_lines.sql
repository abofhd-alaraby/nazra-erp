-- FIX-079 (part 1, posted only): lines of a posted/completed/converted document cannot be
-- inserted, updated or deleted from a client session. Writes made inside SECURITY DEFINER
-- functions (owner postgres / supabase_admin) are not affected. Approved/pending freezing is
-- NOT in this file: see supabase/pending/FIX-079b_*.sql.
-- The exemption uses current_user (the execution role), which a client cannot change. It does
-- not use a session flag: a flag could be set from a client session.

CREATE OR REPLACE FUNCTION public._parent_doc_status(_parent text, _id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $f$
DECLARE _s text;
BEGIN
  EXECUTE format('SELECT status::text FROM public.%I WHERE id = $1', _parent) INTO _s USING _id;
  RETURN _s;
END $f$;
REVOKE ALL ON FUNCTION public._parent_doc_status(text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._parent_doc_status(text,uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_child_lines()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  _parent text := TG_ARGV[0];
  _fk     text := TG_ARGV[1];
  _pid    uuid;
  _status text;
  _frozen boolean := false;
BEGIN
  -- This function is SECURITY INVOKER on purpose: current_user is the role that runs the write.
  -- Writes made inside SECURITY DEFINER functions run as the owner and pass here.
  IF current_user IN ('postgres','supabase_admin') THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  FOR _pid IN
    SELECT DISTINCT x FROM (
      SELECT CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN (to_jsonb(OLD)->>_fk)::uuid END AS x
      UNION ALL
      SELECT CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN (to_jsonb(NEW)->>_fk)::uuid END
    ) s WHERE x IS NOT NULL
  LOOP
    _status := public._parent_doc_status(_parent, _pid);
    _frozen := CASE _parent
      WHEN 'invoices'          THEN _status = 'completed' OR public._has_posted_journal('invoice', _pid)
      WHEN 'purchase_invoices' THEN _status IN ('posted','paid')
      WHEN 'goods_receipts'    THEN _status = 'posted'
      WHEN 'delivery_notes'    THEN _status IN ('in_transit','delivered')
      WHEN 'sales_orders'      THEN _status = 'completed'
      WHEN 'purchase_orders'   THEN _status = 'completed'
      WHEN 'quotations'        THEN _status = 'completed'
      WHEN 'quotes'            THEN _status = 'converted'
      ELSE false END;
    IF _frozen THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_LINES_FROZEN: % % is %', _parent, _pid, _status
        USING ERRCODE = 'check_violation',
              HINT = 'مستند مرحّل أو مكتمل: لا تُعدَّل بنوده. استخدم مستندًا عكسيًا.';
    END IF;
  END LOOP;
  RETURN COALESCE(NEW, OLD);
END $$;
-- trigger function: no direct EXECUTE needed for callers
REVOKE ALL ON FUNCTION public.guard_child_lines() FROM PUBLIC, anon;

DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('invoice_items','invoices','invoice_id'),
    ('purchase_invoice_items','purchase_invoices','invoice_id'),
    ('goods_receipt_items','goods_receipts','receipt_id'),
    ('delivery_note_items','delivery_notes','delivery_id'),
    ('sales_order_items','sales_orders','order_id'),
    ('purchase_order_items','purchase_orders','order_id'),
    ('quotation_items','quotations','quotation_id'),
    ('quote_items','quotes','quote_id')) v(child,parent,fk)
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_guard_child_lines_posted ON public.%I', r.child);
    EXECUTE format('CREATE TRIGGER trg_guard_child_lines_posted BEFORE INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.guard_child_lines(%L,%L)', r.child, r.parent, r.fk);
  END LOOP;
END $$;
