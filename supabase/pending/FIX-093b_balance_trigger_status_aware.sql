-- FIX-093b (PENDING, NOT APPLIED, DESIGN FOR REVIEW). Replaces the FIX-093 void_invoice balance block (that file is withdrawn).
-- Live definition saved before any change: /downloads/update_customer_balance_on_invoice-LIVE-before-fix093.txt (taken 2026-12-04 ~15:01 EET).
-- Rule: an invoice contributes total_amount to its customer's balance unless status = 'cancelled' (then 0).
--   INSERT: add new contribution.  UPDATE: subtract old contribution from OLD.customer_id, add new contribution to NEW.customer_id.  DELETE: subtract old contribution.
-- This also covers a direct status = 'cancelled' write and a customer_id change (the live function ignores customer_id changes).
-- NOT done here: void_invoice is untouched in this file (its balance block is simply not added). Existing divergent balances are NOT changed by this
-- function; they need the one-time recompute the engineer sequenced after the tests. An already-cancelled invoice whose total is still counted in a
-- balance stays counted until that recompute (contribution old=0, new=0, so no delta).
CREATE OR REPLACE FUNCTION public.update_customer_balance_on_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _old numeric := 0;
  _new numeric := 0;
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    _old := CASE WHEN OLD.status = 'cancelled' THEN 0 ELSE COALESCE(OLD.total_amount, 0) END;
  END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN
    _new := CASE WHEN NEW.status = 'cancelled' THEN 0 ELSE COALESCE(NEW.total_amount, 0) END;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF _new <> 0 THEN
      UPDATE customers SET current_balance = COALESCE(current_balance, 0) + _new WHERE id = NEW.customer_id;
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.customer_id IS NOT DISTINCT FROM NEW.customer_id THEN
      IF _new - _old <> 0 THEN
        UPDATE customers SET current_balance = COALESCE(current_balance, 0) + (_new - _old) WHERE id = NEW.customer_id;
      END IF;
    ELSE
      IF _old <> 0 THEN
        UPDATE customers SET current_balance = COALESCE(current_balance, 0) - _old WHERE id = OLD.customer_id;
      END IF;
      IF _new <> 0 THEN
        UPDATE customers SET current_balance = COALESCE(current_balance, 0) + _new WHERE id = NEW.customer_id;
      END IF;
    END IF;
  ELSIF TG_OP = 'DELETE' THEN
    IF _old <> 0 THEN
      UPDATE customers SET current_balance = COALESCE(current_balance, 0) - _old WHERE id = OLD.customer_id;
    END IF;
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$function$;
-- Rollback: re-create the saved live definition above.
-- Open items measured/tested before apply: (1) source_type 'invoice' vs 'sales_invoice' in void_invoice's journal lookup; (2) two concurrent voids (FOR UPDATE + status guard
-- on void_invoice's final UPDATE); (3) credit-note amounts; (4) tests: customer with two invoices, void one -> balance equals the other exactly; reversal journal debits=credits and
-- net zero; fixture built through the real posting path; run as a user with delete permission and one without (expect 42501).
