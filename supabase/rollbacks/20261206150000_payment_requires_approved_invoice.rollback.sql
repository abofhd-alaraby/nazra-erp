-- 20261206150000_payment_requires_approved_invoice.rollback
--
-- Removes the payment guard. Nothing else to restore: the migration changes no
-- data, only adds a trigger and its function.

DROP TRIGGER IF EXISTS zzz_payment_requires_approved_invoice ON public.payments;
DROP FUNCTION IF EXISTS public.require_approved_invoice_for_payment();
