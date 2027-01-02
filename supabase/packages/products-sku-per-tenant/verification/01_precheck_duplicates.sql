-- باندل ٢ — فحص التكرارات قبل التنفيذ (قراءة فقط)
\echo '=== 1) القيد الحالي'
SELECT conname, pg_get_constraintdef(oid) AS def
FROM pg_constraint WHERE conrelid='public.products'::regclass AND contype='u';

\echo '=== 2) نفس الـsku في شركتين (لازم صفر)'
SELECT sku, count(DISTINCT tenant_id) AS companies, string_agg(tenant_id::text, ',') AS tenants
FROM public.products WHERE sku IS NOT NULL
GROUP BY sku HAVING count(DISTINCT tenant_id) > 1;

\echo '=== 3) نفس الـsku مرتين في نفس الشركة (لازم صفر)'
SELECT tenant_id, sku, count(*) FROM public.products WHERE sku IS NOT NULL
GROUP BY tenant_id, sku HAVING count(*) > 1;

\echo '=== 4) صفوف بـtenant_id فاضي (مش هيمسكها القيد الجديد)'
SELECT count(*) AS null_tenant_products FROM public.products WHERE tenant_id IS NULL;

\echo '=== 5) توزيع الأصناف'
SELECT tenant_id, count(*) AS products, count(sku) AS with_sku FROM public.products GROUP BY tenant_id ORDER BY 1;
