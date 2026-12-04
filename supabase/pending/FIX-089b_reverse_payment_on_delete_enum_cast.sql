-- APPLIED 2026-12-04 14:20:26 Cairo (one batch with 089a,089b,089,088,091). Smoke + regression after: ok. Rollback: supabase/pending/rollback/
-- FIX-089b (APPLIED): reverse_payment_on_delete: the CASE returned text for the enum column invoices.payment_status, so deleting ANY payment
-- linked to an invoice failed with 42804 and the whole delete aborted (measured 2026-12-04 14:14, ROLLBACK). Fixed with ::payment_status casts.
-- Independent of the app.writer flag (FIX-089). Rollback: supabase/pending/rollback/FIX-089b_rollback.sql (restores the failing original).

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
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) <= 0 THEN 'pending'::payment_status
        WHEN GREATEST(0, COALESCE(paid_amount, 0) - OLD.amount) < total_amount THEN 'partial'::payment_status
        ELSE 'paid'::payment_status
      END
    WHERE id = OLD.invoice_id;
  END IF;

  RETURN OLD;
END;
$function$;
