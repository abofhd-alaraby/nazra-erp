-- Rollback for 20270102170000_doc_write_guard_a1.sql
-- Drops every policy the package adds, then the guard function. Nothing else is touched.

BEGIN;

DROP POLICY IF EXISTS doc_write_guard_update ON public.invoices;
DROP POLICY IF EXISTS doc_write_guard_insert ON public.invoices;
DROP POLICY IF EXISTS doc_write_guard_update ON public.purchase_invoices;
DROP POLICY IF EXISTS doc_write_guard_insert ON public.purchase_invoices;

DROP FUNCTION IF EXISTS private.doc_post_allowed(text);

COMMIT;
