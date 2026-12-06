-- suppliers.current_balance is computed in the database, same pattern as customers (20261205190000)
-- and the cash register (20261205170000).
-- Formula: opening_balance + purchase invoices (status posted or paid) - supplier payments.
-- Positive = we owe the supplier.
-- Why invoices and not purchase orders: the liability is created when the invoice is posted
-- (post_purchase_invoice books the journal), not when the order is placed.
-- Why drafts are left out (customers count drafts, suppliers do not on purpose): a draft purchase
-- invoice has no journal entry and no liability yet. There is no supplier return / debit note table, so none is counted.
-- Backfill check on the 3 live suppliers: stored 0, no invoices, no payments, no purchase orders. Every difference is 0.
ALTER TABLE public.suppliers ADD COLUMN IF NOT EXISTS opening_balance numeric(12,2) NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION public.recompute_supplier_balance(p_supplier_id uuid)
RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v numeric;
BEGIN
  IF p_supplier_id IS NULL THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.suppliers WHERE id = p_supplier_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT s.opening_balance
       + COALESCE((SELECT SUM(i.total_amount) FROM public.purchase_invoices i WHERE i.supplier_id = s.id AND i.status IN ('posted','paid')),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.supplier_payments p WHERE p.supplier_id = s.id),0)
    INTO v FROM public.suppliers s WHERE s.id = p_supplier_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.suppliers SET current_balance = v WHERE id = p_supplier_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $f$;
REVOKE ALL ON FUNCTION public.recompute_supplier_balance(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.lock_supplier_for_doc() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE a uuid; b uuid;
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN a := OLD.supplier_id; END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN b := NEW.supplier_id; END IF;
  IF a IS NOT NULL AND b IS NOT NULL AND a > b THEN
    PERFORM 1 FROM suppliers WHERE id = b FOR UPDATE; PERFORM 1 FROM suppliers WHERE id = a FOR UPDATE;
  ELSE
    IF a IS NOT NULL THEN PERFORM 1 FROM suppliers WHERE id = a FOR UPDATE; END IF;
    IF b IS NOT NULL AND b IS DISTINCT FROM a THEN PERFORM 1 FROM suppliers WHERE id = b FOR UPDATE; END IF;
  END IF;
  RETURN COALESCE(NEW, OLD);
END $f$;
REVOKE ALL ON FUNCTION public.lock_supplier_for_doc() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sync_supplier_balance_from_doc() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN PERFORM public.recompute_supplier_balance(OLD.supplier_id); END IF;
  IF TG_OP IN ('INSERT','UPDATE') AND (TG_OP = 'INSERT' OR NEW.supplier_id IS DISTINCT FROM OLD.supplier_id) THEN PERFORM public.recompute_supplier_balance(NEW.supplier_id); END IF;
  RETURN COALESCE(NEW, OLD);
END $f$;
REVOKE ALL ON FUNCTION public.sync_supplier_balance_from_doc() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER zzz_lock_supplier_purchase_invoices BEFORE INSERT OR DELETE OR UPDATE OF supplier_id, total_amount, status ON public.purchase_invoices FOR EACH ROW EXECUTE FUNCTION public.lock_supplier_for_doc();
CREATE TRIGGER zzz_lock_supplier_payments BEFORE INSERT OR DELETE OR UPDATE OF supplier_id, amount ON public.supplier_payments FOR EACH ROW EXECUTE FUNCTION public.lock_supplier_for_doc();
CREATE TRIGGER zzz_sync_supplier_balance_purchase_invoices AFTER INSERT OR DELETE OR UPDATE OF supplier_id, total_amount, status ON public.purchase_invoices FOR EACH ROW EXECUTE FUNCTION public.sync_supplier_balance_from_doc();
CREATE TRIGGER zzz_sync_supplier_balance_payments AFTER INSERT OR DELETE OR UPDATE OF supplier_id, amount ON public.supplier_payments FOR EACH ROW EXECUTE FUNCTION public.sync_supplier_balance_from_doc();

-- the balance is no longer writable from outside; new suppliers start at opening_balance
CREATE OR REPLACE FUNCTION public.guard_supplier_balance() RETURNS trigger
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
REVOKE ALL ON FUNCTION public.guard_supplier_balance() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zzz_guard_supplier_balance BEFORE INSERT OR UPDATE ON public.suppliers FOR EACH ROW EXECUTE FUNCTION public.guard_supplier_balance();

-- removed in the same change: the only other writer (no caller in src or edge functions)
DROP FUNCTION IF EXISTS public.atomic_supplier_balance_update(uuid, numeric);

CREATE OR REPLACE FUNCTION public.record_supplier_payment(_supplier_id uuid, _amount numeric, _payment_method text, _payment_date date, _reference_number text DEFAULT NULL::text, _notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _id uuid;
  _tenant uuid;
BEGIN
  -- Guard: supplier payments belong to whoever manages the supplier ledger.
  -- NOTE: section 'payments' is shared with customer payments, and the sales role
  -- legitimately holds payments/create for those; gating supplier payments on
  -- payments/create therefore let a sales user post a supplier payment (measured).
  -- The section table only has view/create/edit/delete, so the supplier side is
  -- gated on suppliers/edit: accountant and admin pass, sales/warehouse/hr/viewer do not.
  IF NOT public.check_section_permission(auth.uid(), 'suppliers', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  _tenant := public.get_current_tenant();
  IF _tenant IS NULL THEN
    RAISE EXCEPTION 'no tenant for current user';
  END IF;
  IF _amount IS NULL OR _amount <= 0 THEN
    RAISE EXCEPTION 'invalid amount';
  END IF;

  -- Idempotency: the same reference for the same supplier is the same payment.
  -- A double click or a resend must not post a second payment and a second journal.
  IF _reference_number IS NOT NULL AND btrim(_reference_number) <> '' THEN
    SELECT id INTO _id
      FROM public.supplier_payments
     WHERE tenant_id = _tenant
       AND supplier_id = _supplier_id
       AND reference_number = _reference_number
     LIMIT 1;
    IF _id IS NOT NULL THEN
      RETURN _id;
    END IF;
  END IF;

  INSERT INTO public.supplier_payments (
    tenant_id, supplier_id, amount, payment_method, payment_date,
    reference_number, notes, created_by
  ) VALUES (
    _tenant, _supplier_id, _amount, _payment_method::public.payment_method, _payment_date,
    _reference_number, _notes, auth.uid()
  ) RETURNING id INTO _id;

  UPDATE public.suppliers
     SET last_transaction_date = _payment_date,
         updated_at = now()
   WHERE id = _supplier_id;

  -- Post the accounting entry (AP debit / cash-bank credit). Never blocks the payment.
  PERFORM public.create_journal_for_supplier_payment(_id);

  RETURN _id;
END
$function$;
