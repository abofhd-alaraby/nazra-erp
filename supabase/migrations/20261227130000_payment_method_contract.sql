-- =============================================
-- The invoice-payment method contract, in one place
--
-- public.payment_method is the authority for an invoice payment. It carries five values:
--   cash · bank_transfer · credit · advance_payment · installment
-- The app reads the same five from src/domain/payments/paymentMethods.ts, the Edge function from
-- supabase/functions/_shared/payment-methods.ts, and the two copies are held equal by a unit test.
--
-- This file makes the database half explicit and idempotent: every value the app lists must exist
-- in the enum, so a build from scratch cannot end up with a narrower enum than the code expects.
-- ALTER TYPE ... ADD VALUE IF NOT EXISTS is a no-op on a database that already has them.
--
-- A separate domain, deliberately not touched here: public.expenses.payment_method is TEXT with
-- CHECK (payment_method IN ('cash','bank','card')) — an older three-value list that
-- 20260424190033 maps to CASH/BANK for the journal. Widening it is a different decision.
--
-- NOT APPLIED to the published database — it already carries all five values.
-- =============================================

BEGIN;

DO $enum$
DECLARE
  v_value text;
  v_labels text[];
BEGIN
  FOREACH v_value IN ARRAY ARRAY['cash','bank_transfer','credit','advance_payment','installment'] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid
       WHERE t.typname = 'payment_method' AND t.typnamespace = 'public'::regnamespace
         AND e.enumlabel = v_value
    ) THEN
      EXECUTE format('ALTER TYPE public.payment_method ADD VALUE %L', v_value);
    END IF;
  END LOOP;

  SELECT array_agg(e.enumlabel::text ORDER BY e.enumlabel) INTO v_labels
    FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid
   WHERE t.typname = 'payment_method' AND t.typnamespace = 'public'::regnamespace;

  IF v_labels IS DISTINCT FROM array['advance_payment','bank_transfer','cash','credit','installment'] THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_ENUM_DRIFT: enum carries %, expected the five the app lists', v_labels;
  END IF;
END
$enum$;

COMMENT ON TYPE public.payment_method IS
  'Invoice-payment methods. One list, mirrored in src/domain/payments/paymentMethods.ts and supabase/functions/_shared/payment-methods.ts. Not the expense list (public.expenses.payment_method: cash/bank/card).';

COMMIT;
