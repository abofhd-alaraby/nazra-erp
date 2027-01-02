-- رجوع باندل ٢ — يرجّع القيد العالمي. بيفشل لو بقى فيه نفس الـsku في شركتين (الفحص قبله إلزامي).
BEGIN;
ALTER TABLE public.products DROP CONSTRAINT IF EXISTS products_tenant_id_sku_key;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM (
    SELECT sku FROM public.products WHERE sku IS NOT NULL GROUP BY sku HAVING count(*) > 1
  ) d;
  IF n > 0 THEN
    RAISE EXCEPTION 'P2_ROLLBACK_BLOCKED: % sku values now repeat across companies; resolve them first', n;
  END IF;
END $$;

ALTER TABLE public.products ADD CONSTRAINT products_sku_key UNIQUE (sku);
COMMIT;
