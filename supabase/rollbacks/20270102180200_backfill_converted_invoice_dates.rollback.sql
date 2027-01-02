-- رجوع الملف ٣ — يرجّع الـ١٢ فاتورة لتاريخ 2026-12-26 واستحقاق 2027-01-25 (قيم القياس قبل التغيير)
-- مقيس ٢ يناير ٢٠٢٧ ١٢:٠٠ UTC: الـ١٢ كلهم invoice_date=2026-12-26 · due_date=2027-01-25 · بلا قيود وبلا دفعات.
UPDATE public.invoices i
   SET invoice_date = DATE '2026-12-26',
       due_date     = DATE '2027-01-25',
       updated_at   = now()
  FROM public.sales_orders so
 WHERE so.id = i.order_id
   AND i.invoice_date = so.order_date
   AND (i.invoice_date <> DATE '2026-12-26' OR i.due_date <> DATE '2027-01-25');
