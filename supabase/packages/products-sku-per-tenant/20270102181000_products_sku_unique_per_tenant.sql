-- باندل ٢ — products.sku فريد لكل شركة، مش عالميًا
-- NOT APPLIED. DDL على جدول أصناف مالية ⇒ مراجعة شريك قبل التنفيذ.
-- مقيس ٢ يناير ٢٠٢٧ ١١:٥٩ UTC على المنشورة:
--   products_sku_key = UNIQUE (sku)  — القيد الوحيد على sku.
--   مفيش (tenant_id, sku) خالص. الفهارس: products_pkey, products_sku_key, idx_products_tenant.
--   مفيش أي تكرار: لا نفس الـsku في شركتين، ولا نفس الـsku مرتين في نفس الشركة.
--   ٨٠ صنف / ٤٠ لكل شركة / كلهم عندهم sku / صفر sku فاضي.
-- ملاحظة: tenant_id على products عمود nullable، وUNIQUE (tenant_id, sku) مش بيمنع تكرار
--   صفوف tenant_id فيها NULL. مفيش صف كده دلوقتي، وضبط NOT NULL على tenant_id بند منفصل.

BEGIN;

ALTER TABLE public.products DROP CONSTRAINT IF EXISTS products_sku_key;

ALTER TABLE public.products
  ADD CONSTRAINT products_tenant_id_sku_key UNIQUE (tenant_id, sku);

COMMIT;

SELECT conname, pg_get_constraintdef(oid) AS def
FROM pg_constraint
WHERE conrelid = 'public.products'::regclass AND contype = 'u'
ORDER BY conname;
