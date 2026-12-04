-- FIX-081c: the guard must not depend on a tenant-filtered, caller-context function.
-- Problem (measured 12:55:30): after FIX-081 the guard saw status NULL for any connection without a
-- user (service_role) and treated it as "not frozen". Also _has_posted_journal filters by
-- get_current_tenant(), so it is false for service_role.
-- Fix: internal functions in schema "private" (PostgREST exposes only public and graphql_public),
-- no tenant filter, whitelist of the 8 parent tables, error (not NULL) if the parent row is missing,
-- and a check that the child tenant equals the parent tenant.
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $f$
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
END $f$;

CREATE OR REPLACE FUNCTION private.has_posted_journal(_source_type text, _source_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $f$
  SELECT EXISTS (SELECT 1 FROM public.journals
                 WHERE source_type = _source_type AND source_id = _source_id
                   AND COALESCE(is_posted,false) = true);
$f$;

REVOKE ALL ON FUNCTION private.doc_state(text,uuid), private.has_posted_journal(text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.doc_state(text,uuid), private.has_posted_journal(text,uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_child_lines()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public','pg_temp' AS $f$
DECLARE
  _parent text := TG_ARGV[0];
  _fk     text := TG_ARGV[1];
  _pid    uuid;
  _status text;
  _ptenant uuid;
  _frozen boolean := false;
  _child_tenant uuid;
BEGIN
  -- SECURITY INVOKER on purpose: current_user is the role that runs the write.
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
    SELECT d._status, d._tenant INTO _status, _ptenant FROM private.doc_state(_parent, _pid) d;
    IF TG_OP IN ('INSERT','UPDATE') THEN
      _child_tenant := NULLIF(to_jsonb(NEW)->>'tenant_id','')::uuid;
      IF _child_tenant IS NOT NULL AND _child_tenant IS DISTINCT FROM _ptenant THEN
        RAISE EXCEPTION 'CHILD_TENANT_MISMATCH: % % belongs to another company', _parent, _pid
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
    _frozen := CASE _parent
      WHEN 'invoices'          THEN _status = 'completed' OR private.has_posted_journal('invoice', _pid)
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
END $f$;
