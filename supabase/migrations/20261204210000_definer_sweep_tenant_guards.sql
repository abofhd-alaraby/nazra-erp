-- SECURITY DEFINER sweep (asked by main after void_invoice turned out to read any
-- company's invoice by id).
--
-- The sweep listed every SECURITY DEFINER function in public that takes a uuid and whose
-- body never mentions a tenant, then removed the helpers, the triggers and the ones
-- already guarded. What is left needing a guard:
--
--   batch_validate_delete(uuid[])   returns customer name + open invoice count for the
--                                   ids it is given, from any company. Read-only leak.
--   compute_permission_matrix(uuid) returns any user's section matrix by id. Read-only.
--
-- Already safe, checked and left alone:
--   decrypt_totp_secret   guards with auth.uid() = _user_id or admin.
--   mark_event_processed  EXECUTE is service_role only.
--   void_invoice          fixed in 20261204200000.
--
-- No data exists in a second company to demonstrate the leak with (every customer and
-- invoice row today lives in the test company), so this is closed by construction rather
-- than by a captured foreign row.

CREATE OR REPLACE FUNCTION public.batch_validate_delete(p_ids uuid[])
 RETURNS TABLE(customer_id uuid, customer_name text, open_invoice_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT c.id, c.name, COUNT(i.id)
  FROM unnest(p_ids) AS cid(id)
  JOIN customers c ON c.id = cid.id
  JOIN invoices i ON i.customer_id = c.id AND i.payment_status IN ('pending', 'partial')
  WHERE c.tenant_id = public.get_current_tenant()
  GROUP BY c.id, c.name
  HAVING COUNT(i.id) > 0;
$function$;

CREATE OR REPLACE FUNCTION public.compute_permission_matrix(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _is_admin BOOLEAN;
  _custom_role_id UUID;
  _matrix JSONB := '{}'::jsonb;
BEGIN
  -- a user's matrix is his own business, or an admin's
  IF auth.uid() IS NOT NULL
     AND auth.uid() IS DISTINCT FROM _user_id
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  _is_admin := has_role(_user_id, 'admin');
  IF _is_admin THEN
    RETURN jsonb_build_object('is_admin', true, 'sections', '*'::jsonb);
  END IF;

  SELECT custom_role_id INTO _custom_role_id FROM user_roles WHERE user_id = _user_id LIMIT 1;
  IF _custom_role_id IS NULL THEN
    RETURN jsonb_build_object('is_admin', false, 'sections', '{}'::jsonb);
  END IF;

  SELECT jsonb_object_agg(
    section,
    jsonb_build_object(
      'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete
    )
  ) INTO _matrix
  FROM role_section_permissions
  WHERE role_id = _custom_role_id;

  RETURN jsonb_build_object('is_admin', false, 'sections', COALESCE(_matrix, '{}'::jsonb));
END $function$;
