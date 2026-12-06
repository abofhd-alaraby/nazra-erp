-- 20261206150000_payment_requires_approved_invoice
--
-- A payment belongs to an approved invoice. Money recorded against a draft has no
-- accounting document behind it: the draft is in no journal, no sale and no
-- receivable, so the payment sits on nothing.
--
-- Same rule everywhere else in the system: public.is_approved_invoice(status,
-- approval_status) — approval_status = 'approved' and status <> 'cancelled'.
--
-- This closes every writer, not only the edge function: process-payment, the
-- direct insert from MultiInvoiceSettlement, and anything added later.
--
-- Decisions behind the shape (2026-12-06):
--   - A payment without an invoice_id stays allowed: a customer advance is real
--     and process-payment accepts it today.
--   - The guard covers INSERT and UPDATE OF invoice_id, amount. Editing the amount
--     of an existing payment that sits on a non-approved document is refused with a
--     clear message instead of passing silently. 10 payments on the live project are
--     in that state (139,725); they keep working as data and are resolved by the
--     test-data migration item, but they cannot be edited until then.
--   - Name starts with zzz_ so it runs after set_tenant_id_default,
--     trg_generate_payment_number and zzz_lock_customer_payments.
--   - Existing rows are not validated: a trigger applies forward only.

CREATE OR REPLACE FUNCTION public.require_approved_invoice_for_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status   document_status;
  v_approval text;
  v_customer uuid;
  v_number   text;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT i.status, i.approval_status, i.customer_id, i.invoice_number
    INTO v_status, v_approval, v_customer, v_number
    FROM public.invoices i
   WHERE i.id = NEW.invoice_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PAYMENT_INVOICE_NOT_FOUND: الفاتورة % مش موجودة', NEW.invoice_id
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT public.is_approved_invoice(v_status, v_approval) THEN
    RAISE EXCEPTION 'PAYMENT_ON_UNAPPROVED_INVOICE: مينفعش يتسجل أو يتعدل مبلغ دفعة على الفاتورة % لأنها مش معتمدة (الحالة: % / %). لازم تتصلح أو تتشال الأول',
      v_number, v_status, COALESCE(v_approval, 'null')
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'PAYMENT_CUSTOMER_MISMATCH: عميل الدفعة مختلف عن عميل الفاتورة %', v_number
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS zzz_payment_requires_approved_invoice ON public.payments;

CREATE TRIGGER zzz_payment_requires_approved_invoice
BEFORE INSERT OR UPDATE OF invoice_id, amount ON public.payments
FOR EACH ROW EXECUTE FUNCTION public.require_approved_invoice_for_payment();
