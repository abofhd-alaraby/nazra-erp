-- 20261209142300_invoice_paid_amount_measured_values.apply.sql
--
-- HISTORICAL RECORD — NOT EXECUTABLE.  |  سجل تاريخي — غير قابل للتنفيذ.
--
-- This is the record of a one-time data correction that was executed on the published database
-- on 2026-12-09 12:23 UTC (14:23 EET), moved out of migration 20261209142300 on 2026-12-26 so that
-- a clean build from the repository can complete (see that migration's header).
--
-- IDENTIFIERS REMOVED 2026-12-26.
-- The repository is public. The two target invoice ids and their invoice numbers were replaced by
-- placeholders, and the placeholders are deliberately not valid values, so this file cannot run by
-- accident. The originals are kept in the project's Drive record (نظرة Nazra ERP), not here.
--
-- Nothing else changed: the functions, the guard, the checks and the abort conditions are exactly
-- as they were executed. Only the four values below were substituted:
--   <<INVOICE_ID_1>>      <<INVOICE_NUMBER_1>>
--   <<INVOICE_ID_2>>      <<INVOICE_NUMBER_2>>
--
-- There is no instruction here for running this file, and there will not be: it is a record of
-- something that already happened, not a step in any procedure.

BEGIN;

-- ---------------------------------------------------------------------------------------------
-- 8  ONE-TIME CORRECTION - two rows, by id, and only if both are the rows we mean.
--    The triggers in parts 2, 3 and 7 only fire on a new payments, credit_notes or total_amount
--    event, so an invoice that is already stored wrong stays wrong. This part recomputes exactly
--    two rows.
--    It is not a scope query on purpose: an invoice with only a draft credit note, or a cancelled
--    invoice, must not be touched by a repair, and a wider scope would do exactly that.
--    BOTH ROWS MUST BE THERE, WITH THE INVOICE NUMBER WE EXPECT, or the whole transaction aborts:
--    recompute returns silently when the id is not found, so without this check a missing row
--    would print "changed 0" and read like success.
--    The guard in part 5 is already installed here, so these two writes go through
--    recompute_invoice_paid_amount, which is the only thing allowed to write the two columns.
--    Every change is printed as a NOTICE, and any change outside these two ids aborts the whole
--    transaction.
-- ---------------------------------------------------------------------------------------------
DO $onetime$
DECLARE
  v_found   integer;
  v_required integer := 2;
  v_changed integer;
  v_outside integer;
  r         record;
BEGIN
  CREATE TEMP TABLE _paid_before ON COMMIT DROP AS
    SELECT i.id, i.invoice_number, i.paid_amount, i.payment_status FROM public.invoices i;

  -- both target rows, with the invoice number each one is supposed to carry
  SELECT count(*) INTO v_found
    FROM public.invoices i
   WHERE (i.id = '<<INVOICE_ID_1>>'::uuid AND i.invoice_number = '<<INVOICE_NUMBER_1>>')
      OR (i.id = '<<INVOICE_ID_2>>'::uuid AND i.invoice_number = '<<INVOICE_NUMBER_2>>');

  RAISE NOTICE 'ONETIME required_rows=% found_rows=%', v_required, v_found;

  IF v_found <> v_required THEN
    RAISE EXCEPTION 'ONETIME_TARGET_ROWS_MISSING'
      USING ERRCODE = '42501',
            DETAIL  = format('required %s row(s), found %s: every target id must exist with its expected invoice number before this file runs', v_required, v_found);
  END IF;

  PERFORM public.recompute_invoice_paid_amount('<<INVOICE_ID_1>>'::uuid, NULL);
  PERFORM public.recompute_invoice_paid_amount('<<INVOICE_ID_2>>'::uuid, NULL);

  FOR r IN
    SELECT b.invoice_number,
           b.paid_amount    AS before_paid,
           i.paid_amount    AS after_paid,
           b.payment_status AS before_status,
           i.payment_status AS after_status
      FROM _paid_before b
      JOIN public.invoices i ON i.id = b.id
     WHERE b.paid_amount    IS DISTINCT FROM i.paid_amount
        OR b.payment_status IS DISTINCT FROM i.payment_status
     ORDER BY b.invoice_number
  LOOP
    RAISE NOTICE 'ONETIME changed % : paid % -> % | status % -> %',
      r.invoice_number, r.before_paid, r.after_paid, r.before_status, r.after_status;
  END LOOP;

  SELECT count(*) INTO v_changed
    FROM _paid_before b
    JOIN public.invoices i ON i.id = b.id
   WHERE b.paid_amount    IS DISTINCT FROM i.paid_amount
      OR b.payment_status IS DISTINCT FROM i.payment_status;

  SELECT count(*) INTO v_outside
    FROM _paid_before b
    JOIN public.invoices i ON i.id = b.id
   WHERE (b.paid_amount    IS DISTINCT FROM i.paid_amount
       OR b.payment_status IS DISTINCT FROM i.payment_status)
     AND i.id NOT IN ('<<INVOICE_ID_1>>'::uuid,
                      '<<INVOICE_ID_2>>'::uuid);

  RAISE NOTICE 'ONETIME required_rows=% changed_rows=% changed_outside_the_two_ids=%',
    v_required, v_changed, v_outside;

  IF v_outside > 0 THEN
    RAISE EXCEPTION 'ONETIME_CORRECTION_TOUCHED_OTHER_ROWS'
      USING ERRCODE = '42501',
            DETAIL  = v_outside || ' invoice row(s) outside the two target ids changed - transaction aborted';
  END IF;
END
$onetime$;

COMMIT;
