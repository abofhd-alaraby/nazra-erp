BEGIN;
INSERT INTO public.quotes (tenant_id, quote_number, customer_id, quote_date, valid_until, status,
                           subtotal, discount_amount, tax_amount, total_amount, notes,
                           created_by, created_at, updated_at)
SELECT q.tenant_id, q.quotation_number, q.customer_id, q.created_at::date, COALESCE(q.valid_until, (q.created_at::date + 30)),
       CASE q.status
         WHEN 'pending'   THEN 'sent'::public.quote_status
         WHEN 'approved'  THEN 'accepted'::public.quote_status
         WHEN 'cancelled' THEN 'rejected'::public.quote_status
         WHEN 'completed' THEN 'converted'::public.quote_status
         ELSE 'draft'::public.quote_status
       END,
       q.subtotal, q.discount_amount, q.tax_amount, q.total_amount, q.notes,
       q.created_by, q.created_at, q.updated_at
FROM public.quotations q
WHERE NOT EXISTS (
  SELECT 1 FROM public.quotes x
  WHERE x.quote_number = q.quotation_number AND x.tenant_id = q.tenant_id
);
INSERT INTO public.quote_items (tenant_id, quote_id, product_id, variant_id, quantity,
                                unit_price, discount_percentage, total_price, notes, created_at)
SELECT qi.tenant_id, qq.id, qi.product_id, qi.variant_id, qi.quantity::numeric,
       qi.unit_price, qi.discount_percentage, qi.total_price, qi.notes, qi.created_at
FROM public.quotation_items qi
JOIN public.quotations q ON q.id = qi.quotation_id
JOIN public.quotes qq ON qq.quote_number = q.quotation_number AND qq.tenant_id = q.tenant_id
WHERE NOT EXISTS (
  SELECT 1 FROM public.quote_items z
  WHERE z.quote_id = qq.id AND z.created_at = qi.created_at
    AND z.product_id IS NOT DISTINCT FROM qi.product_id
);
COMMIT;
