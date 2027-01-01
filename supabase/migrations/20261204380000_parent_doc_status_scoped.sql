-- Security fix: _parent_doc_status was SECURITY DEFINER, took a table name from the caller and ignored
-- the tenant, so any signed-in user could read the status of a document in another company (measured
-- 2026-12-04 12:53:48: own tenant 'posted', other tenant 'posted').
-- Now: only the 8 parent tables are accepted, and a row of another tenant returns NULL.
CREATE OR REPLACE FUNCTION public._parent_doc_status(_parent text, _id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $f$
DECLARE _s text;
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RETURN NULL;
  END IF;
  EXECUTE format('SELECT status::text FROM public.%I WHERE id = $1 AND tenant_id = public.get_current_tenant()', _parent)
    INTO _s USING _id;
  RETURN _s;
END $f$;
