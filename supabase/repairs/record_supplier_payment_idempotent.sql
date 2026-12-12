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
     SET current_balance = COALESCE(current_balance, 0) - _amount,
         last_transaction_date = _payment_date,
         updated_at = now()
   WHERE id = _supplier_id;

  -- Post the accounting entry (AP debit / cash-bank credit). Never blocks the payment.
  PERFORM public.create_journal_for_supplier_payment(_id);

  RETURN _id;
END
$function$;

