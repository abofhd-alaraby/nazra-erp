-- د-6 (تكملة): باقي دوال التقارير المالية تقرأ من نفس تعريف الاعتماد is_approved_invoice.
-- get_customer_chart_data، get_monthly_sales_decline، get_platform_stats كانت بتجمع total_amount من كل الفواتير
-- بما فيها غير المعتمدة، فكانت الأرقام تختلف عن الداشبورد. الأجسام من الكتالوج الحي بالحد الأدنى من التعديل.


-- get_customer_chart_data
CREATE OR REPLACE FUNCTION public.get_customer_chart_data(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _monthly_data jsonb;
  _top_products jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Monthly totals (invoices & payments) for chart rendering
  SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.month), '[]'::jsonb)
  INTO _monthly_data
  FROM (
    SELECT
      TO_CHAR(d.month, 'YYYY-MM') AS month,
      COALESCE(inv.total, 0) AS invoice_total,
      COALESCE(inv.cnt, 0) AS invoice_count,
      COALESCE(pay.total, 0) AS payment_total,
      COALESCE(pay.cnt, 0) AS payment_count
    FROM (
      SELECT DISTINCT DATE_TRUNC('month', created_at) AS month
      FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status)
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM payments WHERE customer_id = _customer_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM invoices WHERE customer_id = _customer_id AND public.is_approved_invoice(status, approval_status)
      GROUP BY 1
    ) inv ON inv.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM payments WHERE customer_id = _customer_id
      GROUP BY 1
    ) pay ON pay.month = d.month
    ORDER BY d.month DESC
    LIMIT 24
  ) m;

  -- Top products by revenue
  SELECT COALESCE(jsonb_agg(row_to_json(tp) ORDER BY tp.total_revenue DESC), '[]'::jsonb)
  INTO _top_products
  FROM (
    SELECT
      p.name AS product_name,
      SUM(ii.quantity) AS total_quantity,
      SUM(ii.total_price) AS total_revenue
    FROM invoice_items ii
    JOIN invoices i ON i.id = ii.invoice_id
    JOIN products p ON p.id = ii.product_id
    WHERE i.customer_id = _customer_id AND public.is_approved_invoice(i.status, i.approval_status)
    GROUP BY p.id, p.name
    ORDER BY total_revenue DESC
    LIMIT 10
  ) tp;

  RETURN jsonb_build_object(
    'monthly_data', _monthly_data,
    'top_products', _top_products
  );
END;
$function$;

-- get_monthly_sales_decline
CREATE OR REPLACE FUNCTION public.get_monthly_sales_decline()
 RETURNS TABLE(customer_id uuid, customer_name text, customer_phone text, recent_sales numeric, previous_sales numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH window_invoices AS (
    SELECT i.customer_id, i.total_amount,
      CASE WHEN i.created_at >= now() - interval '30 days' THEN 'recent' ELSE 'previous' END AS bucket
    FROM public.invoices i
    WHERE i.created_at >= now() - interval '60 days'
      AND i.tenant_id = public.get_current_tenant()
      AND public.is_approved_invoice(i.status, i.approval_status)
  )
  SELECT c.id, c.name, c.phone,
    COALESCE(SUM(CASE WHEN wi.bucket = 'recent' THEN wi.total_amount END), 0)::numeric,
    COALESCE(SUM(CASE WHEN wi.bucket = 'previous' THEN wi.total_amount END), 0)::numeric
  FROM window_invoices wi
  JOIN public.customers c ON c.id = wi.customer_id
  GROUP BY c.id, c.name, c.phone
  HAVING COALESCE(SUM(CASE WHEN wi.bucket = 'previous' THEN wi.total_amount END), 0) > 0;
$function$;

-- get_platform_stats
CREATE OR REPLACE FUNCTION public.get_platform_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result jsonb;
BEGIN
  IF NOT is_platform_admin() THEN
    RAISE EXCEPTION 'Access denied: not a platform admin';
  END IF;

  SELECT jsonb_build_object(
    'total_tenants', (SELECT COUNT(*) FROM public.tenants),
    'active_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = true),
    'suspended_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = false),
    'total_users', (SELECT COUNT(*) FROM public.profiles),
    'basic_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'basic'),
    'professional_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'professional'),
    'enterprise_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'enterprise'),
    'monthly_invoices', (SELECT COUNT(*) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status)),
    'monthly_revenue', (SELECT COALESCE(SUM(total_amount), 0) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status))
  ) INTO result;

  RETURN result;
END;
$function$;
