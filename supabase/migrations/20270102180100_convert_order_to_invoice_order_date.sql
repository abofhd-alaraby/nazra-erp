-- باندل ١ / ملف ٢ — convert_order_to_invoice يمرّر تاريخ أمر البيع كتاريخ فاتورة واستحقاقها
-- NOT APPLIED. مراجعة شريك قبل التنفيذ (دالة مالية).
-- مقيس ٢ يناير ٢٠٢٧ ١١:٥٩ UTC: النسخة الحيّة = نسخة المستودع حرفيًا، وINSERT بتاعها
--   مش بيذكر invoice_date (فبياخد DEFAULT CURRENT_DATE) ولا بيشتق due_date غير من CURRENT_DATE.
-- التغيير: عمودين في الـINSERT:
--   invoice_date = v_order.order_date
--   due_date     = v_order.order_date + 30
-- قرار محمد ٢ يناير ٢٠٢٧ ١٤:٠٦: الاستحقاق مشتق من تاريخ المستند مش من يوم الإدخال
--   (فاتورة بتاريخ يوليو وdue_date في يناير = غلط).
-- باقي الجسم زي ما هو بالحرف.

CREATE OR REPLACE FUNCTION public.convert_order_to_invoice(p_order_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant UUID;
  v_order RECORD;
  v_inv_id UUID;
  v_inv_no TEXT;
  v_existing UUID;
  v_item_count INT;
BEGIN
  PERFORM set_config('app.writer', 'convert_order_to_invoice', true);
  IF NOT public.check_section_permission(auth.uid(), 'invoices', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;

  IF v_order.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot invoice a cancelled order'; END IF;

  SELECT id INTO v_existing FROM public.invoices WHERE order_id = p_order_id LIMIT 1;
  IF v_existing IS NOT NULL THEN RAISE EXCEPTION 'Invoice already exists for this order: %', v_existing; END IF;

  SELECT COUNT(*) INTO v_item_count FROM public.sales_order_items WHERE order_id = p_order_id;
  IF v_item_count = 0 THEN RAISE EXCEPTION 'Cannot invoice an order with no items'; END IF;

  IF COALESCE(v_order.total_amount, 0) <= 0 THEN
    RAISE EXCEPTION 'Cannot invoice an order with zero total';
  END IF;

  v_inv_no := 'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6);

  INSERT INTO public.invoices (tenant_id, invoice_number, order_id, customer_id, status, payment_status,
                               subtotal, discount_amount, tax_amount, total_amount,
                               invoice_date, due_date, notes, created_by)
  VALUES (v_tenant, v_inv_no, p_order_id, v_order.customer_id, 'pending', 'pending',
          v_order.subtotal, v_order.discount_amount, v_order.tax_amount, v_order.total_amount,
          v_order.order_date, (v_order.order_date + 30), v_order.notes, auth.uid())
  RETURNING id INTO v_inv_id;

  INSERT INTO public.invoice_items (tenant_id, invoice_id, product_id, variant_id, quantity, unit_price,
                                    discount_percentage, total_price, notes)
  SELECT v_tenant, v_inv_id, product_id, variant_id, quantity, unit_price, discount_percentage, total_price, notes
  FROM public.sales_order_items WHERE order_id = p_order_id;

  UPDATE public.sales_orders SET status = 'completed' WHERE id = p_order_id;
  RETURN v_inv_id;
END $function$;
