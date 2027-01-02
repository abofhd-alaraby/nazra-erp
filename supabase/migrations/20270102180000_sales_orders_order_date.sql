-- باندل ١ / ملف ١ — عمود تاريخ المستند على sales_orders
-- NOT APPLIED. مراجعة شريك قبل التنفيذ (DDL على جدول مستندات).
-- مقيس ٢ يناير ٢٠٢٧ ١١:٥٩ UTC على المنشورة duturldzxmligtqhnzwx:
--   sales_orders أعمده: id, order_number, quotation_id, customer_id, status, subtotal,
--   discount_amount, tax_amount, total_amount, delivery_date, delivery_address, notes,
--   created_by, created_at, updated_at, tenant_id  — مفيش أي عمود تاريخ مستند.
--   sales_orders = ١٢ صف، كلهم محوّلين لفاتورة.
-- التاريخ بتوقيت القاهرة (قرار محمد: يوم العمل يبدأ ٠٠:٠٠ القاهرة).
-- idempotent: يتنفّذ مرتين من غير ضرر.

ALTER TABLE public.sales_orders
  ADD COLUMN IF NOT EXISTS order_date date;

UPDATE public.sales_orders
   SET order_date = (created_at AT TIME ZONE 'Africa/Cairo')::date
 WHERE order_date IS NULL;

ALTER TABLE public.sales_orders
  ALTER COLUMN order_date SET DEFAULT ((now() AT TIME ZONE 'Africa/Cairo')::date);

ALTER TABLE public.sales_orders
  ALTER COLUMN order_date SET NOT NULL;

COMMENT ON COLUMN public.sales_orders.order_date IS
  'تاريخ مستند أمر البيع (بتوقيت القاهرة). الافتراضي يوم الإنشاء؛ يُستخدم كتاريخ فاتورة التحويل ومرجع استحقاقها.';

SELECT count(*) AS total, count(order_date) AS with_date, min(order_date) AS oldest, max(order_date) AS newest
FROM public.sales_orders;
