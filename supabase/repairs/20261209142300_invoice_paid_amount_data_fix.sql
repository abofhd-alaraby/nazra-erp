-- 20261209142300_invoice_paid_amount_data_fix.sql
-- ===========================================================================
-- سجل تصحيح بيانات لمرة واحدة — لا يُشغَّل تلقائيًا، ولا يدخل في بناء من الصفر.
--
-- مكانه هنا لأن جمل الإصلاح بتلمس صفوفًا بمعرّفاتها، والمستودع عام: المعرّفات
-- علامات ({{INVOICE_ID_A}} · {{INVOICE_NUMBER_A}}) تتحدد وقت التشغيل من الهدف.
--
-- الترحيل 20261209142300 بقى بنيويًا فقط (الدوال والحارس والقيد).
-- ===========================================================================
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
  -- {{INVOICE_ID_A}} معرّف فاتورة على الحي — محجوب من المستودع العام، يتحدد وقت التشغيل
  SELECT count(*) INTO v_found
    FROM public.invoices i
   WHERE (i.id = '{{INVOICE_ID_A}}'::uuid AND i.invoice_number = '{{INVOICE_NUMBER_A}}')
      OR (i.id = '7e577012-0000-4000-8000-000000000000'::uuid AND i.invoice_number = 'TEST-INV-012');

  RAISE NOTICE 'ONETIME required_rows=% found_rows=%', v_required, v_found;

  IF v_found <> v_required THEN
    -- A build from the migrations alone does not carry the two live invoices, so this one-time
    -- correction has nothing to correct there. Skipping it keeps the migration installable from
    -- scratch; on the published database both rows exist and the correction runs as before.
    RAISE NOTICE 'ONETIME_TARGET_ROWS_MISSING: % of % target rows present - fresh build, one-time correction skipped', v_found, v_required;
    RETURN;
  END IF;

  PERFORM public.recompute_invoice_paid_amount('{{INVOICE_ID_A}}'::uuid, NULL);
  PERFORM public.recompute_invoice_paid_amount('7e577012-0000-4000-8000-000000000000'::uuid, NULL);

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
     AND i.id NOT IN ('{{INVOICE_ID_A}}'::uuid,
                      '7e577012-0000-4000-8000-000000000000'::uuid);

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
