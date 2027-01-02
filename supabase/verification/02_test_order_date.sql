-- باندل ١ — اختبار سلوكي داخل معاملة، بيتلغي في الآخر (BEGIN ... ROLLBACK)
-- محتاج psql: psql "$DB" -v ON_ERROR_STOP=1 -v uid='<uuid مستخدم عنده صلاحية sales_orders/invoices>' -f 02_test_order_date.sql
-- الطريقة زي باقي اختبارات المستودع: set local role authenticated + jwt claims.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', json_build_object('sub', :'uid', 'role', 'authenticated')::text, true);

-- شركة أولاد الشيخ

DO $$
DECLARE
  v_customer uuid; v_product uuid; v_order uuid; v_inv uuid; v_date date; v_inv_date date;
BEGIN
  SELECT id INTO v_customer FROM public.customers LIMIT 1;
  SELECT id INTO v_product  FROM public.products  LIMIT 1;

  INSERT INTO public.sales_orders (tenant_id, order_number, customer_id, status,
                                   subtotal, discount_amount, tax_amount, total_amount, order_date)
  VALUES (public.get_current_tenant(), 'TEST-P1-0001', v_customer, 'approved',
          1000, 0, 140, 1140, DATE '2026-03-15')
  RETURNING id, order_date INTO v_order, v_date;

  INSERT INTO public.sales_order_items (tenant_id, order_id, product_id, quantity, unit_price, total_price)
  VALUES (public.get_current_tenant(), v_order, v_product, 1, 1000, 1000);

  v_inv := public.convert_order_to_invoice(v_order);

  SELECT invoice_date INTO v_inv_date FROM public.invoices WHERE id = v_inv;
  IF v_inv_date IS DISTINCT FROM v_date THEN
    RAISE EXCEPTION 'FAIL: invoice_date % <> order_date %', v_inv_date, v_date;
  END IF;
  RAISE NOTICE 'PASS: invoice_date = order_date = %', v_inv_date;

  IF (SELECT due_date FROM public.invoices WHERE id = v_inv) IS DISTINCT FROM (v_date + 30) THEN
    RAISE EXCEPTION 'FAIL: due_date % <> order_date+30 %',
      (SELECT due_date FROM public.invoices WHERE id = v_inv), (v_date + 30);
  END IF;
  RAISE NOTICE 'PASS: due_date = order_date + 30 = %', (v_date + 30);

  -- الطلب التاني: عمود مفقود؟ لازم يفشل لو مفيش default
  BEGIN
    INSERT INTO public.sales_orders (tenant_id, order_number, customer_id, status, subtotal, total_amount)
    VALUES (public.get_current_tenant(), 'TEST-P1-0002', v_customer, 'draft', 10, 10);
    RAISE NOTICE 'PASS: default order_date = %', (SELECT order_date FROM public.sales_orders WHERE order_number='TEST-P1-0002');
  EXCEPTION WHEN not_null_violation THEN
    RAISE EXCEPTION 'FAIL: order_date has no default';
  END;
END $$;

ROLLBACK;
