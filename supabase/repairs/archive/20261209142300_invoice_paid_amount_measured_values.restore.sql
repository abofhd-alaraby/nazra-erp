-- معرّفات محجوبة من المستودع العام — تتحدد وقت التشغيل
-- 20261209142300_invoice_paid_amount_measured_values.restore.sql
-- sha256(body, before the identifiers were redacted) = e8352ef2dc29fb9778c092735edf1c7d08146e07377431dfab408de0f5707c3c
-- sha256(body, now)                                 = 2162ef63f7920dfba0674fe1f1b707e928f4643e97bde7afa9ec13c68ba195e4
--
-- Data restore for the two invoice rows corrected by the one-time block inside 20261209142300_invoice_paid_amount_single_writer.sql.
-- Holds the measured before/after values of those rows. Not run anywhere. Not pushed.
BEGIN;

DO $restore$
DECLARE
  v_n int;
  r   record;
BEGIN
  -- the package installs a BEFORE UPDATE guard on public.invoices that neutralises any write to
  -- paid_amount / payment_status unless app.paid_writer = '1'. This file IS that writer for these
  -- two rows, so it opens the flag here and closes it at the end of this block. Where the guard is
  -- absent (rolled back), both settings are harmless.
  PERFORM set_config('app.paid_writer', '1', true);

  CREATE TEMP TABLE _before ON COMMIT DROP AS
    SELECT i.id, i.invoice_number, i.paid_amount, i.payment_status, i.status, i.approval_status
      FROM public.invoices i;

  -- row 1: {{INVOICE_NUMBER_A}}
  UPDATE public.invoices
     SET paid_amount = 15000.00,
         payment_status = 'partial'::public.payment_status
   WHERE id = '{{INVOICE_ID_A}}'::uuid
     AND invoice_number = '{{INVOICE_NUMBER_A}}'
     AND paid_amount = 16450.00
     AND payment_status = 'partial'::public.payment_status;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RAISE NOTICE 'RESTORE {{INVOICE_NUMBER_A}} rows=%', v_n;
  IF v_n = 0 THEN
    SELECT paid_amount, payment_status INTO r
      FROM public.invoices
     WHERE id = '{{INVOICE_ID_A}}'::uuid
       AND invoice_number = '{{INVOICE_NUMBER_A}}';
    IF NOT FOUND THEN
      RAISE NOTICE 'RESTORE {{INVOICE_NUMBER_A}} SKIPPED: no row with that id and invoice number';
    ELSE
      RAISE NOTICE 'RESTORE {{INVOICE_NUMBER_A}} SKIPPED: found paid_amount=% status=% but the guard expects 16450.00/partial - the row changed after the correction, nothing written', r.paid_amount, r.payment_status;
    END IF;
  END IF;

  -- row 2: TEST-INV-012
  UPDATE public.invoices
     SET paid_amount = 3000.00,
         payment_status = 'partial'::public.payment_status
   WHERE id = '7e577012-0000-4000-8000-000000000000'::uuid
     AND invoice_number = 'TEST-INV-012'
     AND paid_amount = 2020.00
     AND payment_status = 'paid'::public.payment_status;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RAISE NOTICE 'RESTORE TEST-INV-012 rows=%', v_n;
  IF v_n = 0 THEN
    SELECT paid_amount, payment_status INTO r
      FROM public.invoices
     WHERE id = '7e577012-0000-4000-8000-000000000000'::uuid
       AND invoice_number = 'TEST-INV-012';
    IF NOT FOUND THEN
      RAISE NOTICE 'RESTORE TEST-INV-012 SKIPPED: no row with that id and invoice number';
    ELSE
      RAISE NOTICE 'RESTORE TEST-INV-012 SKIPPED: found paid_amount=% status=% but the guard expects 2020.00/paid - the row changed after the correction, nothing written', r.paid_amount, r.payment_status;
    END IF;
  END IF;

  -- what the two rows hold now
  FOR r IN
    SELECT i.invoice_number, i.paid_amount, i.payment_status, b.paid_amount AS before_paid,
           b.payment_status AS before_status, b.status AS before_status_doc, i.status AS now_status_doc,
           b.approval_status AS before_approval, i.approval_status AS now_approval
      FROM public.invoices i
      JOIN _before b ON b.id = i.id
     WHERE i.id IN ('{{INVOICE_ID_A}}'::uuid,
                    '7e577012-0000-4000-8000-000000000000'::uuid)
     ORDER BY i.invoice_number
  LOOP
    RAISE NOTICE 'RESTORE now % : paid % -> % | status % -> % | document status % -> % | approval % -> %',
      r.invoice_number, r.before_paid, r.paid_amount, r.before_status, r.payment_status,
      r.before_status_doc, r.now_status_doc, r.before_approval, r.now_approval;
  END LOOP;

  -- no other invoice row may move
  SELECT count(*) INTO v_n
    FROM _before b
    JOIN public.invoices i ON i.id = b.id
   WHERE b.id NOT IN ('{{INVOICE_ID_A}}'::uuid,
                      '7e577012-0000-4000-8000-000000000000'::uuid)
     AND (b.paid_amount    IS DISTINCT FROM i.paid_amount
       OR b.payment_status IS DISTINCT FROM i.payment_status
       OR b.status         IS DISTINCT FROM i.status
       OR b.approval_status IS DISTINCT FROM i.approval_status);
  RAISE NOTICE 'RESTORE changed_outside_targets=%', v_n;
  IF v_n > 0 THEN
    RAISE EXCEPTION 'RESTORE_TOUCHED_OTHER_ROWS'
      USING ERRCODE = '42501',
            DETAIL  = v_n || ' invoice row(s) other than the two targets changed - transaction aborted';
  END IF;

  -- close the flag this block opened at the top: it is transaction-local and must not outlive the
  -- block, on the normal path or after a caught error
  PERFORM set_config('app.paid_writer', '0', true);
END
$restore$;

COMMIT;
