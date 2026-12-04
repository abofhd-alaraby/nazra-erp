-- Rollback of FIX-089b: original reverse_payment_on_delete body (live, 2026-12-04 14:20 Cairo, before application). NOTE: it raises 42804 when a linked payment is deleted.
CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- Reverse customer balance (ADD back, not subtract)
  UPDATE customers 
  SET current_balance = current_balance + OLD.amount
  WHERE id = OLD.customer_id;

  -- Reverse invoice paid_amount if linked
  IF OLD.invoice_id IS NOT NULL THEN
    UPDATE invoices
    SET 
      paid_amount = GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount),
      payment_status = CASE
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) <= 0 THEN 'pending'
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) < total_amount THEN 'partial'
        ELSE 'paid'
      END
    WHERE id = OLD.invoice_id;
  END IF;

  RETURN OLD;
END;
$function$;
