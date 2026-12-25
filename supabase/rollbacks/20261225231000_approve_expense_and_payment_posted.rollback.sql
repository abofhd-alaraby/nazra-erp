-- 20261225231000_approve_expense_and_payment_posted.rollback.sql
--
-- رجوع ترحيل 20261225231000: بيمسح الدالتين. الدالة approve_invoice_posted مش بتتأثر.
-- بعد الرجوع: approve-expense وprocess-payment لازم يرجعوا لنسخة main اللي كانت شغالة قبل v7:
--   • process-payment: insert في payments بـsupabaseAdmin، وبعده تحديث invoices.paid_amount/
--     payment_status، وبعده postDocument جوه try/catch بيبلع فشل الترحيل (دي النسخة اللي كانت
--     على main وبتشتغل — بس عيبها إن فشل الترحيل بيسيب دفعة بلا قيد).
--   • approve-expense: update لstatus=approved وبعده postDocument في catch.
-- لو الـEdge فضل بنسخة v7 (اللي بتنادي الدوال دي) هيفشل بـfunction does not exist.

BEGIN;

REVOKE ALL ON FUNCTION public.approve_expense_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_payment_posted(uuid) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.approve_expense_posted(uuid);
DROP FUNCTION IF EXISTS public.record_payment_posted(uuid);

COMMIT;
