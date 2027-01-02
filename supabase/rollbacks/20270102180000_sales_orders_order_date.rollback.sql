-- رجوع الملف ١ — يشيل عمود order_date
-- (لو الملف ٢ لسه على الدالة الجديدة، رجّع ٢ الأول)
ALTER TABLE public.sales_orders DROP COLUMN IF EXISTS order_date;
