-- FIX-085 (APPLIED 2026-12-04 14:03:06 Cairo; file content as of commit 404de6d6; the file is kept in pending/ only as the record): tenant_id NOT NULL on the four item tables that still allow NULL.
-- Measured 2026-12-04 13:39 / 13:59 (Cairo) on duturldz: invoice_items, purchase_order_items,
-- quotation_items, sales_order_items have tenant_id nullable; rows with NULL tenant_id: 0 / 0 / 0 / 0;
-- child/parent tenant mismatches: 0. The other four item tables are already NOT NULL.
-- Each of the four has the BEFORE INSERT trigger set_tenant_id_default, so signed-in inserts that omit
-- tenant_id (the front end never sends it, e.g. purchaseOrderRepository.ts, legacyQuotationsRepository.ts)
-- still get the caller's tenant. A service_role insert that omits tenant_id would now fail loudly instead of
-- creating an orphan row that no tenant policy can see.
-- Ships in the same batch as the guard change (partner request); nothing here touches the frozen guard family.
-- Rollback: ALTER TABLE ... ALTER COLUMN tenant_id DROP NOT NULL; (per table)

ALTER TABLE public.invoice_items        ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.purchase_order_items ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.quotation_items      ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.sales_order_items    ALTER COLUMN tenant_id SET NOT NULL;
-- Verify after applying:
--   SELECT table_name, is_nullable FROM information_schema.columns
--    WHERE table_schema='public' AND column_name='tenant_id'
--      AND table_name IN ('invoice_items','purchase_order_items','quotation_items','sales_order_items');  -- all NO
