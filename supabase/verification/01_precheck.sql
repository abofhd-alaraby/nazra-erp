-- باندل ١ — فحص قبل التنفيذ (قراءة فقط، آمن على المنشورة)
\echo '=== 1) الأعمدة والتاريخ الحالي'
SELECT count(*) AS orders,
       count(*) FILTER (WHERE so.id IN (SELECT order_id FROM public.invoices WHERE order_id IS NOT NULL)) AS converted
FROM public.sales_orders so;

SELECT column_name, data_type, column_default, is_nullable
FROM information_schema.columns
WHERE table_schema='public' AND table_name='sales_orders' AND column_name='order_date';

\echo '=== 2) الفجوة الحالية: الأمر × الفاتورة'
SELECT so.tenant_id, so.order_number, so.created_at::date AS order_created,
       i.invoice_number, i.invoice_date, i.due_date,
       (i.invoice_date - so.created_at::date) AS gap_days,
       i.status, i.approval_status, COALESCE(i.paid_amount,0) AS paid,
       (SELECT count(*) FROM public.journals j WHERE j.source_id = i.id) AS journals
FROM public.sales_orders so
JOIN public.invoices i ON i.order_id = so.id
ORDER BY so.tenant_id, so.order_number;

\echo '=== 3) الفترات المالية المتأثرة (لازم تكون open)'
SELECT tenant_id, name, start_date, end_date, status
FROM public.fiscal_periods
WHERE tenant_id IN (SELECT DISTINCT tenant_id FROM public.sales_orders)
  AND start_date <= DATE '2026-12-31' AND end_date >= DATE '2026-07-01'
ORDER BY tenant_id, start_date;

\echo '=== 4) هل رقم الفاتورة بيعتمد على التاريخ؟ (لو بادئة السنة بس، التواريخ كلها 2026 ⇒ مفيش تغيير)'
SELECT min(invoice_date), max(invoice_date) FROM public.invoices WHERE order_id IS NOT NULL;
