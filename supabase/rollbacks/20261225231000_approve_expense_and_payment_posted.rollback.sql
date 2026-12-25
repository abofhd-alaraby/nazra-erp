-- 20261225231000_approve_expense_and_payment_posted.rollback.sql
--
-- رجوع ترحيل 20261225231000: بيمسح الدالتين. الدالة approve_invoice_posted مش بتتأثر.
-- بعد الرجوع: approve-expense وprocess-payment لازم يرجعوا للنداء القديم
-- (postDocument + catch اللي بيبلع الفشل) — وإلا هيفشلوا بـfunction does not exist.

BEGIN;

REVOKE ALL ON FUNCTION public.approve_expense_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_payment_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.approve_expense_posted(uuid);
DROP FUNCTION IF EXISTS public.record_payment_posted(uuid);

COMMIT;
