-- The invoice-payment method contract, as the database sees it.
--
-- Run against a build or a copy, never against the published database:
--   psql "$CONN" -v ON_ERROR_STOP=1 -f supabase/tests/payment_method_contract.sql
-- Everything happens inside a transaction that is rolled back, so it leaves no rows.
--
-- What it proves:
--   1. public.payment_method carries exactly the five values the app and the Edge function list.
--   2. public.payments refuses a value outside the enum (no path stores one).
--   3. public.expenses keeps its own, older three-value domain — the two are not the same list.

BEGIN;

DO $t$
DECLARE
  v_labels text[];
  v_expected constant text[] := array['advance_payment','bank_transfer','cash','credit','installment'];
  v_ok boolean;
BEGIN
  -- 1. the enum
  SELECT array_agg(e.enumlabel::text ORDER BY e.enumlabel)
    INTO v_labels
    FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid
   WHERE t.typname = 'payment_method' AND t.typnamespace = 'public'::regnamespace;
  IF v_labels IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_ENUM_MISMATCH: enum has %, expected %', v_labels, v_expected;
  END IF;

  -- 2. the column refuses a value outside the enum
  v_ok := false;
  BEGIN
    PERFORM 1;
    INSERT INTO public.payments (tenant_id, customer_id, amount, payment_method, payment_number)
    VALUES ('00000000-0000-4000-8000-000000000000'::uuid,
            '00000000-0000-4000-8000-000000000000'::uuid,
            1, 'credit_card', 'TST-PAY-0001');
  EXCEPTION WHEN invalid_text_representation THEN
    v_ok := true;   -- 22P02: not a value of the enum. The row was not written.
  END;
  IF NOT v_ok THEN
    RAISE EXCEPTION 'PAYMENT_METHOD_ENUM_ACCEPTS_UNKNOWN: payments accepted credit_card';
  END IF;

  -- 3. expenses is a different domain and refuses 'credit'
  v_ok := false;
  BEGIN
    INSERT INTO public.expenses (tenant_id, expense_number, amount, payment_method, expense_date)
    VALUES ('00000000-0000-4000-8000-000000000000'::uuid, 'TST-EXP-0001', 1, 'credit', CURRENT_DATE);
  EXCEPTION WHEN check_violation THEN
    v_ok := true;
  END;
  IF NOT v_ok THEN
    RAISE EXCEPTION 'EXPENSE_METHOD_DOMAIN_CHANGED: expenses accepted credit';
  END IF;
END
$t$;

ROLLBACK;
