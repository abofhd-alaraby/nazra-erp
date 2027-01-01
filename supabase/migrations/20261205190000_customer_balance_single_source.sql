-- customers.current_balance is computed in the database, same pattern as the cash register
-- (20261205170000). Formula: opening_balance + invoices (not cancelled) - payments - confirmed credit notes.
-- Backfill check on the 6 live customers: every difference was 0, so opening_balance stays 0.
ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS opening_balance numeric(12,2) NOT NULL DEFAULT 0;

-- formula: opening + invoices(not cancelled) - payments - confirmed credit notes
CREATE OR REPLACE FUNCTION public.recompute_customer_balance(p_customer_id uuid)
RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v numeric;
BEGIN
  IF p_customer_id IS NULL THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT c.opening_balance
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p WHERE p.customer_id = c.id),0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0)
    INTO v FROM public.customers c WHERE c.id = p_customer_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.customers SET current_balance = v WHERE id = p_customer_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $f$;
REVOKE ALL ON FUNCTION public.recompute_customer_balance(uuid) FROM PUBLIC, anon, authenticated;

-- BEFORE: take the customer lock first (ascending id order for two customers) so documents of one customer are serialized
CREATE OR REPLACE FUNCTION public.lock_customer_for_doc() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE a uuid; b uuid;
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN a := OLD.customer_id; END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN b := NEW.customer_id; END IF;
  IF a IS NOT NULL AND b IS NOT NULL AND a > b THEN PERFORM 1 FROM customers WHERE id = b FOR UPDATE; PERFORM 1 FROM customers WHERE id = a FOR UPDATE;
  ELSE
    IF a IS NOT NULL THEN PERFORM 1 FROM customers WHERE id = a FOR UPDATE; END IF;
    IF b IS NOT NULL AND b IS DISTINCT FROM a THEN PERFORM 1 FROM customers WHERE id = b FOR UPDATE; END IF;
  END IF;
  RETURN COALESCE(NEW, OLD);
END $f$;

REVOKE ALL ON FUNCTION public.lock_customer_for_doc() FROM PUBLIC, anon, authenticated;

-- AFTER: recompute both the old and the new customer
CREATE OR REPLACE FUNCTION public.sync_customer_balance_from_doc() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN PERFORM public.recompute_customer_balance(OLD.customer_id); END IF;
  IF TG_OP IN ('INSERT','UPDATE') AND (TG_OP='INSERT' OR NEW.customer_id IS DISTINCT FROM OLD.customer_id) THEN PERFORM public.recompute_customer_balance(NEW.customer_id); END IF;
  RETURN COALESCE(NEW, OLD);
END $f$;

REVOKE ALL ON FUNCTION public.sync_customer_balance_from_doc() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER zzz_lock_customer_invoices BEFORE INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.lock_customer_for_doc();
CREATE TRIGGER zzz_lock_customer_payments BEFORE INSERT OR DELETE OR UPDATE OF customer_id, amount ON public.payments FOR EACH ROW EXECUTE FUNCTION public.lock_customer_for_doc();
CREATE TRIGGER zzz_lock_customer_credit_notes BEFORE INSERT OR DELETE OR UPDATE OF customer_id, amount, status ON public.credit_notes FOR EACH ROW EXECUTE FUNCTION public.lock_customer_for_doc();
CREATE TRIGGER zzz_sync_customer_balance_invoices AFTER INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.sync_customer_balance_from_doc();
CREATE TRIGGER zzz_sync_customer_balance_payments AFTER INSERT OR DELETE OR UPDATE OF customer_id, amount ON public.payments FOR EACH ROW EXECUTE FUNCTION public.sync_customer_balance_from_doc();
CREATE TRIGGER zzz_sync_customer_balance_credit_notes AFTER INSERT OR DELETE OR UPDATE OF customer_id, amount, status ON public.credit_notes FOR EACH ROW EXECUTE FUNCTION public.sync_customer_balance_from_doc();

-- the balance is no longer writable from outside; new customers start at opening_balance
CREATE OR REPLACE FUNCTION public.guard_customer_balance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
BEGIN
  IF TG_OP = 'INSERT' THEN NEW.current_balance := COALESCE(NEW.opening_balance,0); RETURN NEW; END IF;
  IF NEW.opening_balance IS DISTINCT FROM OLD.opening_balance THEN
    NEW.current_balance := OLD.current_balance + (NEW.opening_balance - OLD.opening_balance);
  ELSIF NEW.current_balance IS DISTINCT FROM OLD.current_balance AND COALESCE(current_setting('app.balance_writer', true),'') <> '1' THEN
    NEW.current_balance := OLD.current_balance;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.guard_customer_balance() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zzz_guard_customer_balance BEFORE INSERT OR UPDATE ON public.customers FOR EACH ROW EXECUTE FUNCTION public.guard_customer_balance();

DROP TRIGGER IF EXISTS trg_update_customer_balance_on_invoice ON public.invoices;
DROP FUNCTION IF EXISTS public.update_customer_balance_on_invoice();
DROP FUNCTION IF EXISTS public.atomic_customer_balance_update(uuid, numeric, uuid);
DROP FUNCTION IF EXISTS public.atomic_customer_balance_update(uuid, numeric);

CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_items_total numeric;
  v_validation jsonb;
  v_journal_result jsonb;
  v_stock_result jsonb;
  v_remaining numeric;
BEGIN
  PERFORM set_config('app.writer', 'confirm_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
    WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'confirmed' THEN RAISE EXCEPTION 'Already confirmed'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot confirm cancelled note'; END IF;

  -- Pre-flight validation
  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  -- Recompute amount from items if any exist
  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  -- حماية: إشعار الدائن لا يتجاوز المتبقي على الفاتورة (total_amount - paid_amount)
  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  UPDATE public.invoices
     SET paid_amount = LEAST(COALESCE(total_amount, 0), COALESCE(paid_amount, 0) + v_cn.amount),
         payment_status = CASE
           WHEN COALESCE(paid_amount, 0) + v_cn.amount >= COALESCE(total_amount, 0) THEN 'paid'
           WHEN COALESCE(paid_amount, 0) + v_cn.amount > 0 THEN 'partial'
           ELSE payment_status
         END,
         updated_at = now()
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;

  UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
   WHERE id = p_credit_note_id;

  BEGIN
    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_stock_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  BEGIN
    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_item record;
  v_wh uuid;
  v_journal_result jsonb;
BEGIN
  PERFORM set_config('app.writer', 'cancel_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
  WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Already cancelled'; END IF;

  IF v_cn.status = 'confirmed' THEN
    UPDATE public.invoices
    SET paid_amount = GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount),
        payment_status = (CASE
          WHEN GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount) >= COALESCE(total_amount, 0) THEN 'paid'
          WHEN GREATEST(0, COALESCE(paid_amount, 0) - v_cn.amount) > 0 THEN 'partial'
          ELSE 'pending'
        END)::public.payment_status,
        updated_at = now()
    WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;

    SELECT id INTO v_wh FROM public.warehouses
    WHERE tenant_id = v_tenant AND is_active = true ORDER BY created_at ASC LIMIT 1;

    IF v_wh IS NOT NULL THEN
      FOR v_item IN SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id LOOP
        UPDATE public.product_stock
        SET quantity = GREATEST(0, quantity - v_item.quantity::int), updated_at = now()
        WHERE product_id = v_item.product_id
          AND warehouse_id = v_wh
          AND tenant_id = v_tenant
          AND COALESCE(variant_id::text, '') = COALESCE(v_item.variant_id::text, '');

        INSERT INTO public.stock_movements (
          product_id, variant_id, from_warehouse_id, movement_type, quantity,
          reference_type, reference_id, tenant_id, created_by, notes
        ) VALUES (
          v_item.product_id, v_item.variant_id, v_wh, 'out', v_item.quantity::int,
          'credit_note_cancel', p_credit_note_id, v_tenant, v_user,
          'Reverse of cancelled credit note'
        );
      END LOOP;
    END IF;

    BEGIN
      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
    EXCEPTION WHEN OTHERS THEN
      v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
    END;
  END IF;

  UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
  WHERE id = p_credit_note_id;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;
$function$;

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

CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM set_config('app.writer', 'reverse_payment_on_delete', true);
  -- Reverse invoice paid_amount if linked
  IF OLD.invoice_id IS NOT NULL THEN
    UPDATE invoices
    SET 
      paid_amount = GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount),
      payment_status = CASE
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) <= 0 THEN 'pending'::payment_status
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) < total_amount THEN 'partial'::payment_status
        ELSE 'paid'::payment_status
      END
    WHERE id = OLD.invoice_id;
  END IF;

  RETURN OLD;
END;
$function$;

-- read-only discrepancy report for the reconciliation screen (RLS applies: SECURITY INVOKER)
CREATE OR REPLACE FUNCTION public.get_customer_balance_discrepancies()
RETURNS TABLE(customer_id uuid, customer_name text, opening_balance numeric, invoiced_total numeric,
              paid_total numeric, credit_notes_total numeric, expected_balance numeric,
              recorded_balance numeric, discrepancy numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO 'public' AS $f$
  SELECT x.*, x.expected_balance - x.recorded_balance FROM (
    SELECT c.id, c.name, c.opening_balance,
      COALESCE((SELECT SUM(i.total_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0),
      COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.customer_id = c.id),0),
      COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.opening_balance
        + COALESCE((SELECT SUM(i.total_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0)
        - COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.customer_id = c.id),0)
        - COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.current_balance
    FROM customers c) x(id, name, opening_balance, invoiced_total, paid_total, credit_notes_total, expected_balance, recorded_balance)
  WHERE abs(x.expected_balance - x.recorded_balance) > 0.005;
$f$;
GRANT EXECUTE ON FUNCTION public.get_customer_balance_discrepancies() TO authenticated;
