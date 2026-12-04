-- FIX-097 (PENDING, NOT APPLIED): void_invoice hardening. Supersedes the withdrawn FIX-093. It does NOT touch customers.current_balance: the balance follows the status-aware trigger of FIX-093b (cancelled contributes 0), so a balance block here would subtract twice.
-- Live definition saved before this change: /downloads/void_invoice-LIVE-before-fix.txt (rollback = re-create it byte for byte).
-- Does not touch the guard family (no edit to trg_prevent_approved_invoice_mutation or trg_enforce_invoice_permissions).
-- NOT to be activated until source_type items (a) and (b) are shown from the real posting path (what the real approval writes into journals.source_type / source_id).
-- Changes against the live definition:
--  1. SELECT ... FOR UPDATE on the invoice, so two voids of the same invoice serialize.
--  2. The checks (already cancelled, paid_amount > 0) run on the locked row, i.e. they are re-checked after the lock.
--  3. NO_ORIGINAL_JOURNAL: if the invoice was posted (status approved/completed or approval_status approved) and no original journal is found, RAISE.
--     Live behaviour was to cancel the invoice silently with no reversal.
--  4. A reversal already linked to the original journal raises ALREADY_REVERSED.
--  5. The reversing journal carries reverses_journal_id = original journal.
--  6. UPDATE invoices is conditional (status not cancelled, paid_amount = 0, same tenant), with GET DIAGNOSTICS and RAISE if it did not touch exactly one row.
--  7. The original journal is marked reversed (reversed_by_journal_id), the same column create_journal_reversal writes, so the ALREADY_REVERSED check also sees voids.
--     The customer balance is not touched here (see FIX-093b; without 093b the live behaviour stays: voiding does not change the balance).
-- Also in this file: cancelled is final (new trigger, BEFORE UPDATE), and one reversal per invoice (partial unique index on journals).
-- Decision 16 (cancellation permission, logged reopen) is NOT implemented here: a reopen needs its own design; until then cancelled cannot be left.

CREATE OR REPLACE FUNCTION public.void_invoice(_invoice_id uuid, _reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _inv record;
  _orig_journal record;
  _new_journal_id uuid;
  _new_journal_no text;
  _period_id uuid;
  _line record;
  _ln int := 1;
  _tenant uuid;
  _was_posted boolean;
  _rows int;
BEGIN
  PERFORM set_config('app.writer', 'void_invoice', true);
  -- (1) lock the row: a second void of the same invoice waits here and then sees the new state.
  SELECT * INTO _inv FROM public.invoices WHERE id = _invoice_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found';
  END IF;
  _tenant := _inv.tenant_id;

  IF auth.uid() IS NOT NULL THEN
    IF _tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND';
    END IF;
    IF NOT public.check_section_permission(auth.uid(), 'invoices', 'delete') THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: voiding an invoice needs invoices delete'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- (2) re-checked on the locked row
  IF _inv.status = 'cancelled' THEN
    RAISE EXCEPTION 'Invoice already cancelled';
  END IF;
  IF _inv.paid_amount > 0 THEN
    RAISE EXCEPTION 'Cannot void invoice with payments. Refund payments first.';
  END IF;

  _was_posted := _inv.status IN ('approved', 'completed') OR _inv.approval_status = 'approved';

  SELECT * INTO _orig_journal
  FROM public.journals
  WHERE source_type = 'invoice' AND source_id = _invoice_id
    AND tenant_id = _tenant
  ORDER BY created_at ASC
  LIMIT 1;

  -- (3) a posted invoice with no original journal must not be cancelled silently
  IF _orig_journal.id IS NULL AND _was_posted THEN
    RAISE EXCEPTION 'NO_ORIGINAL_JOURNAL: invoice % was posted but no original journal was found; nothing was cancelled', _invoice_id
      USING ERRCODE = 'P0001';
  END IF;
  -- (4)
  IF _orig_journal.id IS NOT NULL AND _orig_journal.reversed_by_journal_id IS NOT NULL THEN
    RAISE EXCEPTION 'ALREADY_REVERSED: the original journal of invoice % already has a reversal', _invoice_id
      USING ERRCODE = 'P0001';
  END IF;

  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id = _tenant
    AND CURRENT_DATE BETWEEN start_date AND end_date
    AND COALESCE(is_closed, false) = false
  LIMIT 1;

  IF _period_id IS NULL THEN
    RAISE EXCEPTION 'No open fiscal period for today';
  END IF;

  IF _orig_journal.id IS NOT NULL THEN
    _new_journal_no := 'REV-' || to_char(now(), 'YYYYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);

    INSERT INTO public.journals (
      tenant_id, journal_number, journal_date, description,
      fiscal_period_id, source_type, source_id, is_posted, posted_at,
      total_debit, total_credit, created_by, reverses_journal_id
    ) VALUES (
      _tenant, _new_journal_no, CURRENT_DATE,
      'إلغاء الفاتورة ' || _inv.invoice_number || COALESCE(' — ' || _reason, ''),
      _period_id, 'invoice_void', _invoice_id, true, now(),
      _orig_journal.total_credit, _orig_journal.total_debit,
      auth.uid(), _orig_journal.id
    ) RETURNING id INTO _new_journal_id;

    UPDATE public.journals SET reversed_by_journal_id = _new_journal_id WHERE id = _orig_journal.id;

    FOR _line IN
      SELECT account_id, debit_amount, credit_amount, memo
      FROM public.journal_entries
      WHERE journal_id = _orig_journal.id
      ORDER BY line_number
    LOOP
      INSERT INTO public.journal_entries (
        tenant_id, journal_id, line_number, account_id,
        debit_amount, credit_amount, memo
      ) VALUES (
        _tenant, _new_journal_id, _ln, _line.account_id,
        COALESCE(_line.credit_amount, 0), COALESCE(_line.debit_amount, 0),
        'عكس: ' || COALESCE(_line.memo, '')
      );
      _ln := _ln + 1;
    END LOOP;
  END IF;

  -- (6) conditional update, must touch exactly one row
  UPDATE public.invoices
  SET status = 'cancelled',
      rejection_reason = COALESCE(_reason, rejection_reason),
      updated_at = now()
  WHERE id = _invoice_id
    AND tenant_id = _tenant
    AND status <> 'cancelled'
    AND paid_amount = 0;
  GET DIAGNOSTICS _rows = ROW_COUNT;
  IF _rows <> 1 THEN
    RAISE EXCEPTION 'VOID_STATE_CHANGED: invoice % was not updated (rows=%)', _invoice_id, _rows
      USING ERRCODE = 'P0001';
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', _invoice_id,
    'reversing_journal_id', _new_journal_id,
    'reversing_journal_number', _new_journal_no
  );
END;
$function$;

-- Cancelled is final: no status change away from 'cancelled' (a logged reopen is a separate design, decision 16).
CREATE OR REPLACE FUNCTION public.invoice_cancelled_is_final()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF OLD.status = 'cancelled' AND NEW.status IS DISTINCT FROM 'cancelled' THEN
    RAISE EXCEPTION 'CANCELLED_IS_FINAL: invoice % is cancelled and cannot change status', OLD.id
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_invoice_cancelled_final ON public.invoices;
CREATE TRIGGER trg_invoice_cancelled_final
  BEFORE UPDATE OF status ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION public.invoice_cancelled_is_final();

-- One reversal journal per invoice. Measured before writing this: 0 rows with source_type = 'invoice_void' (no duplicates).
CREATE UNIQUE INDEX IF NOT EXISTS journals_one_void_per_invoice
  ON public.journals (source_id) WHERE source_type = 'invoice_void';
