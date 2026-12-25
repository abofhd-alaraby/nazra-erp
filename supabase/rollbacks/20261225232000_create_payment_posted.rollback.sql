-- 20261225232000_create_payment_posted.rollback.sql
-- رجوع: بيمسح create_payment_posted. record_payment_posted (20261225231000) مش بتتأثر،
-- فمسار process-payment لازم يرجع لـrecord_payment_posted + insert قبل الرجوع ده.
BEGIN;
REVOKE ALL ON FUNCTION public.create_payment_posted(jsonb) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.create_payment_posted(jsonb);
COMMIT;
