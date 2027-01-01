-- 3.3-v2 — سكربت الرجوع
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN RAISE NOTICE '3.3 rollback | db=%', current_database(); END $$;

DROP TRIGGER IF EXISTS trg_nz_stock_guard   ON public.product_stock;
DROP TRIGGER IF EXISTS trg_nz_stock_balance ON public.product_stock;
DROP FUNCTION IF EXISTS private.nz_stock_guard();
DROP FUNCTION IF EXISTS private.nz_stock_assert_balance();
DROP FUNCTION IF EXISTS public.nz_stock_adjust(uuid, uuid, numeric, text, uuid);
DROP INDEX IF EXISTS public.idx_stock_movements_prod_var_from;
DROP INDEX IF EXISTS public.idx_stock_movements_prod_var_to;

DO $$
DECLARE n_trg int; n_fn int; n_idx int;
BEGIN
  SELECT count(*) INTO n_trg FROM pg_trigger WHERE tgname IN ('trg_nz_stock_guard','trg_nz_stock_balance') AND NOT tgisinternal;
  SELECT count(*) INTO n_fn FROM pg_proc p JOIN pg_namespace ns ON ns.oid=p.pronamespace
   WHERE (ns.nspname='private' AND p.proname IN ('nz_stock_guard','nz_stock_assert_balance'))
      OR (ns.nspname='public' AND p.proname='nz_stock_adjust');
  SELECT count(*) INTO n_idx FROM pg_indexes WHERE indexname IN ('idx_stock_movements_prod_var_from','idx_stock_movements_prod_var_to');
  RAISE NOTICE '3.3 ROLLBACK VERIFY | triggers_left=% funcs_left=% indexes_left=% (المتوقع 0/0/0)', n_trg, n_fn, n_idx;
END $$;
COMMIT;
