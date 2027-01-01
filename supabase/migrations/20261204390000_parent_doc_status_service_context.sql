-- Regression fix for 20261204380000: the tenant filter made _parent_doc_status return NULL for
-- service_role (no tenant, no auth.uid()), so the posted-lines guard saw no status and let
-- service_role (restore-backup edge function) edit posted purchase invoice lines (measured 12:55:30).
-- A signed-in user (auth.uid() not null) is still limited to their own tenant; internal callers
-- without a user (service_role) are not tenant-filtered.
-- Also: the guard calls _has_posted_journal directly, which service_role cannot execute
-- (42501 on every write to the 8 item tables, measured 12:55:17). Grant it.
GRANT EXECUTE ON FUNCTION public._has_posted_journal(text, uuid) TO service_role;
CREATE OR REPLACE FUNCTION public._parent_doc_status(_parent text, _id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $f$
DECLARE _s text;
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RETURN NULL;
  END IF;
  EXECUTE format('SELECT status::text FROM public.%I WHERE id = $1 AND (auth.uid() IS NULL OR tenant_id = public.get_current_tenant())', _parent)
    INTO _s USING _id;
  RETURN _s;
END $f$;
