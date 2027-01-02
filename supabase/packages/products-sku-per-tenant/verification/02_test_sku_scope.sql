-- باندل ٢ — اختبار القيد الجديد داخل معاملة + ROLLBACK
\set ON_ERROR_STOP off
BEGIN;
-- (أ) نفس الـsku في شركتين ⇒ لازم يعدّي
INSERT INTO public.products (tenant_id, name, sku) VALUES ('a0000000-0000-0000-0000-000000000001','P2-TEST-A','P2-SKU-DUP');
INSERT INTO public.products (tenant_id, name, sku) VALUES ('b0000000-0000-0000-0000-000000000002','P2-TEST-B','P2-SKU-DUP');
\echo 'PASS if both inserts above succeeded (same sku, two companies)'

-- (ب) نفس الـsku مرتين في نفس الشركة ⇒ لازم يرفض
INSERT INTO public.products (tenant_id, name, sku) VALUES ('a0000000-0000-0000-0000-000000000001','P2-TEST-C','P2-SKU-DUP');
\echo 'EXPECTED: duplicate key value violates unique constraint "products_tenant_id_sku_key"'
ROLLBACK;
