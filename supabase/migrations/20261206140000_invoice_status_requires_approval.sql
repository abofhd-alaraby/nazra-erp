-- 20261206140000_invoice_status_requires_approval
--
-- Stops the state that made the P0 bug possible: an invoice whose document
-- status says "approved" while its approval_status says something else.
--
-- 12 rows on the live project are in exactly that state (status = 'approved',
-- approval_status = 'draft'). They are seed/test rows, they are already out of
-- every money figure after P0, and they are left untouched here: this guard only
-- applies forward, to new inserts and updates.
--
-- A trigger rather than a CHECK constraint, because a CHECK would have to be
-- validated against those existing rows and would fail.
--
-- Fires after trg_sync_invoice_status (name sorts later), so the status it sees
-- is the one sync_invoice_status has already derived from approval_status. That
-- keeps legitimate transitions working: un-approving an invoice moves status back
-- to 'pending' first, and then this guard sees a consistent row.

CREATE OR REPLACE FUNCTION public.enforce_invoice_status_requires_approval()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'approved'::public.document_status
     AND NEW.approval_status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'STATUS_REQUIRES_APPROVAL: الفاتورة % حالتها approved بس اعتمادها % — لازم approval_status = approved', NEW.invoice_number, COALESCE(NEW.approval_status, 'null')
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS zz_invoice_status_requires_approval ON public.invoices;

CREATE TRIGGER zz_invoice_status_requires_approval
BEFORE INSERT OR UPDATE OF status, approval_status ON public.invoices
FOR EACH ROW EXECUTE FUNCTION public.enforce_invoice_status_requires_approval();
