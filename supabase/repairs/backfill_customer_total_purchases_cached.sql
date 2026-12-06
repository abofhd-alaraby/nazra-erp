-- backfill_customer_total_purchases_cached
--
-- One-time backfill for customers.total_purchases_cached after the migration of
-- the same name. Run it only with explicit approval: it writes stored numbers.
--
-- Why it is needed: the cached column is maintained by triggers, so it only
-- becomes exact for a customer the next time one of that customer's invoices is
-- inserted, updated or deleted. Until then it keeps the old, draft-inclusive
-- value.
--
-- Pre-check (run first, read-only) - how many customers differ and by how much:
--   BEGIN READ ONLY;
--   SELECT count(*) FILTER (WHERE total_purchases_cached IS DISTINCT FROM expected) AS customers_changed,
--          sum(total_purchases_cached) AS cached_total,
--          sum(expected)               AS expected_total
--     FROM (
--       SELECT c.id, c.total_purchases_cached,
--              coalesce((SELECT sum(i.total_amount) FROM public.invoices i
--                         WHERE i.customer_id = c.id
--                           AND public.is_approved_invoice(i.status, i.approval_status)), 0) AS expected
--         FROM public.customers c) t;
--   ROLLBACK;

BEGIN;

UPDATE public.customers c
   SET total_purchases_cached = coalesce((
         SELECT sum(i.total_amount)
           FROM public.invoices i
          WHERE i.customer_id = c.id
            AND public.is_approved_invoice(i.status, i.approval_status)
       ), 0)
 WHERE c.total_purchases_cached IS DISTINCT FROM coalesce((
         SELECT sum(i.total_amount)
           FROM public.invoices i
          WHERE i.customer_id = c.id
            AND public.is_approved_invoice(i.status, i.approval_status)
       ), 0);

COMMIT;
