-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 45c72c9dfffac4afdb63f7713928f9b47fba2426886e7c3aec2a1c44764b0b8a

-- =====================================================================
-- pkg-merge-customers-fix - rollback (self-contained, no BEGIN/COMMIT)
-- إرجاع للحالة المنشورة — واللي هي حالة معطّلة (الدالة بتفشل في كل نداء)
-- =====================================================================
\set ON_ERROR_STOP on
SELECT pg_advisory_xact_lock(hashtext('nazra-pkg-merge-customers-fix-rollback'));
DO $F_RB_GUARD$
DECLARE v_raw text;
BEGIN
  SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') INTO v_raw FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='merge_customers_atomic';
  IF v_raw IS DISTINCT FROM 'c50cf57c87e3e5aeaff2bddf3ff3a452ff2f978350033407888f082575acb112' THEN
    RAISE EXCEPTION 'ROLLBACK_REFUSED: merge_customers_atomic is not package intended (raw=%)', v_raw;
  END IF;
  RAISE NOTICE 'F_RB_GUARD_OK';
END
$F_RB_GUARD$;

CREATE OR REPLACE FUNCTION public.merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _primary RECORD;
  _duplicate RECORD;
  _current_tenant uuid;
BEGIN
  PERFORM set_config('app.writer', 'merge_customers_atomic', true);
  IF p_primary_id = p_duplicate_id THEN
    RAISE EXCEPTION 'Cannot merge a customer with itself';
  END IF;

  _current_tenant := public.get_current_tenant();
  IF _current_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501';
  END IF;

  SELECT id, name, tenant_id INTO _primary FROM customers WHERE id = p_primary_id;
  SELECT id, name, tenant_id INTO _duplicate FROM customers WHERE id = p_duplicate_id;

  IF _primary.id IS NULL OR _duplicate.id IS NULL THEN
    RAISE EXCEPTION 'Customer not found';
  END IF;

  IF _primary.tenant_id <> _current_tenant OR _duplicate.tenant_id <> _current_tenant THEN
    RAISE EXCEPTION 'Cannot merge customers across tenants' USING ERRCODE = '42501';
  END IF;

  -- Transfer all related records (including customer_notes now)
  UPDATE invoices SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE payments SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE sales_orders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE quotations SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_addresses SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_communications SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_reminders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE credit_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE customer_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE attachments SET entity_id = p_primary_id::text WHERE entity_type = 'customer' AND entity_id = p_duplicate_id::text;

  UPDATE customers SET
    total_purchases_cached = (SELECT COALESCE(SUM(total_amount), 0) FROM invoices WHERE customer_id = p_primary_id),
    invoice_count_cached = (SELECT COUNT(*) FROM invoices WHERE customer_id = p_primary_id)
  WHERE id = p_primary_id;
  -- the balance is recomputed by the document triggers; the duplicate's opening balance moves to the primary
  UPDATE customers SET opening_balance = opening_balance + COALESCE((SELECT opening_balance FROM customers WHERE id = p_duplicate_id),0)
  WHERE id = p_primary_id;

  -- Delete the duplicate
  DELETE FROM customers WHERE id = p_duplicate_id AND tenant_id = _current_tenant;

  RETURN jsonb_build_object(
    'success', true,
    'message', 'تم دمج "' || _duplicate.name || '" في "' || _primary.name || '" بنجاح',
    'primary_id', p_primary_id,
    'deleted_id', p_duplicate_id,
    'credit_notes_transferred', (SELECT COALESCE(SUM(amount),0) FROM credit_notes WHERE customer_id = p_primary_id AND status <> 'cancelled')
  );
END;
$function$;

DO $F_RB_POST$
DECLARE v_raw text;
BEGIN
  SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') INTO v_raw FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='merge_customers_atomic';
  IF v_raw IS DISTINCT FROM 'b34798144ddf4068bf2c62ac2a019aaaacb9b221a228ec5023d8f5bf766bf406' THEN
    RAISE EXCEPTION 'ROLLBACK_MISMATCH: raw=%', v_raw;
  END IF;
  RAISE NOTICE 'F_RB_POST_OK: رجعنا للحالة المنشورة — واللي هي حالة معطّلة: الدالة بتفشل في كل نداء. ده إرجاع للحالة المنشورة، مش إرجاع لحالة سليمة.';
END
$F_RB_POST$;
