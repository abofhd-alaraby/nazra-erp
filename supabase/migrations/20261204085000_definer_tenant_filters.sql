-- 20261204085000_definer_tenant_filters.sql
-- Additive: CREATE OR REPLACE only, no data or policy changes.
-- These SECURITY DEFINER functions take a record id and read it without any tenant
-- filter, so any signed-in member of any company could pull another company's customer
-- or supplier statement, aging, chart or financial summary by guessing an id, and
-- decrypt_totp_secret could return another user's second factor.
-- Each now refuses an id that does not belong to the caller's tenant, and
-- decrypt_totp_secret only decrypts the caller's own secret (admin excepted).

CREATE OR REPLACE FUNCTION public.get_customer_aging(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp)))::integer AS days,
      (i.total_amount - COALESCE(i.paid_amount, 0)) AS outstanding
    FROM invoices i
    WHERE i.customer_id = _customer_id
      AND i.payment_status IN ('pending', 'partial')
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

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
      FROM invoices WHERE customer_id = _customer_id
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM payments WHERE customer_id = _customer_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM invoices WHERE customer_id = _customer_id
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
    WHERE i.customer_id = _customer_id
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

CREATE OR REPLACE FUNCTION public.get_customer_financial_summary(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _total_credit_notes numeric;
  _invoice_count integer;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _invoice_count
  FROM invoices WHERE customer_id = _customer_id;

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM payments WHERE customer_id = _customer_id;

  -- Total credit notes
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_credit_notes
  FROM credit_notes WHERE customer_id = _customer_id AND status != 'cancelled';

  -- DSO: Average days between due_date and last payment date for paid invoices
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_credit_notes', _total_credit_notes,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'invoice_count', _invoice_count,
    'avg_invoice_value', CASE WHEN _invoice_count > 0 THEN ROUND((_total_purchases / _invoice_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso,
    'clv', _total_purchases - _total_credit_notes
  ) INTO _result;

  RETURN _result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_health_score(_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _payment_terms_days integer;
  _total_invoiced numeric;
  _total_paid numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _total_outstanding numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get customer basics
  SELECT credit_limit, current_balance, COALESCE(payment_terms_days, 30)
  INTO _credit_limit, _current_balance, _payment_terms_days
  FROM customers WHERE id = _customer_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Customer not found');
  END IF;

  -- Total invoiced & paid
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_invoiced FROM invoices WHERE customer_id = _customer_id;
  SELECT COALESCE(SUM(amount), 0) INTO _total_paid FROM payments WHERE customer_id = _customer_id;
  _total_outstanding := _total_invoiced - _total_paid;

  -- Credit usage score (30% weight)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بوقف البيع الآجل');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    -- No credit limit set
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30% weight)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      (SELECT MAX(p.payment_date::timestamp) FROM payments p WHERE p.invoice_id = i.id)
      - COALESCE(i.due_date::timestamp, i.created_at::timestamp)
    )) / 86400)
  ))
  INTO _dso
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status = 'paid'
    AND EXISTS (SELECT 1 FROM payments p WHERE p.invoice_id = i.id);

  IF _dso IS NOT NULL THEN
    IF _dso > _payment_terms_days * 2 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط السداد ضعف المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'تأخر في السداد عن المدة المتفق عليها');
    ELSIF _dso > _payment_terms_days * 0.5 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (40% weight) - ratio of 90+ day debt
  SELECT COALESCE(SUM(i.total_amount - COALESCE(i.paid_amount, 0)), 0)
  INTO _overdue_90_amount
  FROM invoices i
  WHERE i.customer_id = _customer_id
    AND i.payment_status IN ('pending', 'partial')
    AND EXTRACT(DAY FROM (now() - COALESCE(i.due_date::timestamp, i.created_at::timestamp))) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من الديون متأخرة +90 يوم — يُنصح بالتحويل لنقدي فقط');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'ديون متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Weighted final score
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.4));

  -- Grade
  _grade := CASE
    WHEN _final_score >= 80 THEN 'excellent'
    WHEN _final_score >= 60 THEN 'good'
    WHEN _final_score >= 40 THEN 'warning'
    ELSE 'critical'
  END;

  RETURN jsonb_build_object(
    'score', _final_score,
    'grade', _grade,
    'credit_score', _credit_score,
    'dso_score', _dso_score,
    'aging_score', _aging_score,
    'dso', _dso,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_statement(_customer_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.customers t
     where t.id = _customer_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  RETURN QUERY
  WITH all_entries AS (
    -- Invoices (debit)
    SELECT
      i.created_at AS entry_date,
      'فاتورة'::text AS entry_type,
      i.invoice_number AS reference,
      i.total_amount AS debit,
      0::numeric AS credit,
      CASE i.payment_status
        WHEN 'paid' THEN 'مسدد'
        WHEN 'partial' THEN 'جزئي'
        ELSE 'معلق'
      END AS status
    FROM invoices i
    WHERE i.customer_id = _customer_id
    
    UNION ALL
    
    -- Payments (credit)
    SELECT
      p.payment_date::timestamptz AS entry_date,
      'دفعة'::text AS entry_type,
      p.payment_number AS reference,
      0::numeric AS debit,
      p.amount AS credit,
      'مسدد'::text AS status
    FROM payments p
    WHERE p.customer_id = _customer_id
    
    UNION ALL
    
    -- Credit Notes (credit)
    SELECT
      cn.created_at AS entry_date,
      'مرتجع'::text AS entry_type,
      cn.credit_note_number AS reference,
      0::numeric AS debit,
      cn.amount AS credit,
      CASE cn.status
        WHEN 'approved' THEN 'معتمد'
        ELSE 'معلق'
      END AS status
    FROM credit_notes cn
    WHERE cn.customer_id = _customer_id
      AND cn.status != 'cancelled'
  ),
  filtered AS (
    SELECT * FROM all_entries ae
    WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
      AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
    ORDER BY ae.entry_date ASC, ae.entry_type ASC
  )
  SELECT
    f.entry_date,
    f.entry_type,
    f.reference,
    f.debit,
    f.credit,
    SUM(f.debit - f.credit) OVER (ORDER BY f.entry_date ASC, f.entry_type ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance,
    f.status
  FROM filtered f;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30 AND outstanding > 0)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60 AND outstanding > 0)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90 AND outstanding > 0)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90 AND outstanding > 0)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*) FILTER (WHERE outstanding > 0)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - po.created_at::timestamp))::integer AS days,
      GREATEST(0, po.total_amount - COALESCE((
        SELECT SUM(sp.amount) FROM supplier_payments sp 
        WHERE sp.supplier_id = po.supplier_id
      ) * (po.total_amount / NULLIF((
        SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id
      ), 0)), 0)) AS outstanding
    FROM purchase_orders po
    WHERE po.supplier_id = _supplier_id
      AND po.status NOT IN ('cancelled')
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_supplier_chart_data(_supplier_id uuid)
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
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Monthly totals (purchase orders & payments)
  SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.month), '[]'::jsonb)
  INTO _monthly_data
  FROM (
    SELECT
      TO_CHAR(d.month, 'YYYY-MM') AS month,
      COALESCE(po.total, 0) AS purchase_total,
      COALESCE(po.cnt, 0) AS purchase_count,
      COALESCE(pay.total, 0) AS payment_total,
      COALESCE(pay.cnt, 0) AS payment_count
    FROM (
      SELECT DISTINCT DATE_TRUNC('month', created_at) AS month
      FROM purchase_orders WHERE supplier_id = _supplier_id
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM supplier_payments WHERE supplier_id = _supplier_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM purchase_orders WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) po ON po.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM supplier_payments WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) pay ON pay.month = d.month
    ORDER BY d.month DESC
    LIMIT 24
  ) m;

  -- Top products purchased from this supplier
  SELECT COALESCE(jsonb_agg(row_to_json(tp) ORDER BY tp.total_cost DESC), '[]'::jsonb)
  INTO _top_products
  FROM (
    SELECT
      p.name AS product_name,
      SUM(poi.quantity) AS total_quantity,
      SUM(poi.total_price) AS total_cost
    FROM purchase_order_items poi
    JOIN purchase_orders po ON po.id = poi.purchase_order_id
    JOIN products p ON p.id = poi.product_id
    WHERE po.supplier_id = _supplier_id
    GROUP BY p.id, p.name
    ORDER BY total_cost DESC
    LIMIT 10
  ) tp;

  RETURN jsonb_build_object(
    'monthly_data', _monthly_data,
    'top_products', _top_products
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _order_count integer;
  _pending_order_count integer;
  _last_order_date timestamptz;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases from purchase orders
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _order_count
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Pending order count
  SELECT COUNT(*)
  INTO _pending_order_count
  FROM purchase_orders WHERE supplier_id = _supplier_id AND status IN ('pending', 'draft');

  -- Last order date
  SELECT MAX(created_at)
  INTO _last_order_date
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM supplier_payments WHERE supplier_id = _supplier_id;

  -- DSO: Average days between order date and payment date
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      sp.payment_date::timestamp - po.created_at::timestamp
    )) / 86400)
  ))
  INTO _dso
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'order_count', _order_count,
    'pending_order_count', _pending_order_count,
    'last_order_date', _last_order_date,
    'avg_order_value', CASE WHEN _order_count > 0 THEN ROUND((_total_purchases / _order_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso
  ) INTO _result;

  RETURN _result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _rating integer;
  _total_purchases numeric;
  _total_payments numeric;
  _total_outstanding numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _rating_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get supplier basics
  SELECT s.credit_limit, s.current_balance, COALESCE(s.rating, 0)
  INTO _credit_limit, _current_balance, _rating
  FROM suppliers s WHERE s.id = _supplier_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Supplier not found');
  END IF;

  -- Totals
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_purchases FROM purchase_orders WHERE supplier_id = _supplier_id AND status != 'cancelled';
  SELECT COALESCE(SUM(amount), 0) INTO _total_payments FROM supplier_payments WHERE supplier_id = _supplier_id;
  _total_outstanding := GREATEST(0, _total_purchases - _total_payments);

  -- Credit usage score (30%)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بالسداد قبل طلبات جديدة');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان محدد — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30%)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (sp.payment_date::timestamp - po.created_at::timestamp)) / 86400)
  ))
  INTO _dso
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  IF _dso IS NOT NULL THEN
    IF _dso > 90 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع جداً (+90 يوم)');
    ELSIF _dso > 60 THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع (+60 يوم)');
    ELSIF _dso > 30 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (20%)
  SELECT COALESCE(SUM(
    GREATEST(0, po.total_amount - COALESCE(
      (SELECT SUM(sp2.amount) FROM supplier_payments sp2 WHERE sp2.supplier_id = po.supplier_id)
      * (po.total_amount / NULLIF((SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id AND po2.status != 'cancelled'), 0))
    , 0))
  ), 0)
  INTO _overdue_90_amount
  FROM purchase_orders po
  WHERE po.supplier_id = _supplier_id
    AND po.status != 'cancelled'
    AND EXTRACT(DAY FROM (now() - po.created_at::timestamp)) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من المستحقات متأخرة +90 يوم');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'مستحقات متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Rating score (20%) — unique to suppliers
  IF _rating >= 4 THEN
    _rating_score := 100;
  ELSIF _rating = 3 THEN
    _rating_score := 70;
  ELSIF _rating = 2 THEN
    _rating_score := 40;
    _recommendations := array_append(_recommendations, 'تقييم المورد منخفض — يُنصح بمراجعة الأداء');
  ELSIF _rating = 1 THEN
    _rating_score := 15;
    _recommendations := array_append(_recommendations, 'تقييم المورد سيء — يُنصح بالبحث عن بدائل');
  ELSE
    _rating_score := 50; -- No rating set
  END IF;

  -- Weighted final score: credit 30%, dso 30%, aging 20%, rating 20%
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.2) + (_rating_score * 0.2));

  _grade := CASE
    WHEN _final_score >= 80 THEN 'excellent'
    WHEN _final_score >= 60 THEN 'good'
    WHEN _final_score >= 40 THEN 'warning'
    ELSE 'critical'
  END;

  RETURN jsonb_build_object(
    'score', _final_score,
    'grade', _grade,
    'credit_score', _credit_score,
    'dso_score', _dso_score,
    'aging_score', _aging_score,
    'rating_score', _rating_score,
    'dso', _dso,
    'rating', _rating,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  RETURN QUERY
  WITH all_entries AS (
    -- Purchase Orders (debit - we owe the supplier)
    SELECT
      po.created_at AS entry_date,
      'أمر شراء'::text AS entry_type,
      po.order_number AS reference,
      po.total_amount AS debit,
      0::numeric AS credit,
      CASE po.status
        WHEN 'completed' THEN 'مكتمل'
        WHEN 'approved' THEN 'معتمد'
        WHEN 'pending' THEN 'معلق'
        ELSE po.status
      END AS status
    FROM purchase_orders po
    WHERE po.supplier_id = _supplier_id

    UNION ALL

    -- Supplier Payments (credit - we paid the supplier)
    SELECT
      sp.payment_date::timestamptz AS entry_date,
      'دفعة'::text AS entry_type,
      sp.payment_number AS reference,
      0::numeric AS debit,
      sp.amount AS credit,
      'مسدد'::text AS status
    FROM supplier_payments sp
    WHERE sp.supplier_id = _supplier_id
  ),
  filtered AS (
    SELECT * FROM all_entries ae
    WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
      AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
    ORDER BY ae.entry_date ASC, ae.entry_type ASC
  )
  SELECT
    f.entry_date,
    f.entry_type,
    f.reference,
    f.debit,
    f.credit,
    SUM(f.debit - f.credit) OVER (ORDER BY f.entry_date ASC, f.entry_type ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance,
    f.status
  FROM filtered f;
END;
$function$;

CREATE OR REPLACE FUNCTION public.recalc_account_balance(p_account_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_normal text;
  v_debit numeric;
  v_credit numeric;
  v_balance numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.accounts t
     where t.id = p_account_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  IF p_account_id IS NULL THEN RETURN; END IF;

  SELECT normal_balance::text INTO v_normal
  FROM public.chart_of_accounts WHERE id = p_account_id;
  IF v_normal IS NULL THEN RETURN; END IF;

  SELECT COALESCE(SUM(e.debit_amount), 0), COALESCE(SUM(e.credit_amount), 0)
    INTO v_debit, v_credit
  FROM public.journal_entries e
  JOIN public.journals j ON j.id = e.journal_id
  WHERE e.account_id = p_account_id
    AND j.is_posted = true;

  IF lower(v_normal) = 'credit' THEN
    v_balance := v_credit - v_debit;
  ELSE
    v_balance := v_debit - v_credit;
  END IF;

  UPDATE public.chart_of_accounts
     SET current_balance = v_balance,
         updated_at = now()
   WHERE id = p_account_id
     AND current_balance IS DISTINCT FROM v_balance;
END
$function$;

CREATE OR REPLACE FUNCTION public.decrypt_totp_secret(_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _enc bytea;
  _key text;
BEGIN
  -- a user's second factor is only decryptable for that user, or by an admin
  if auth.uid() is distinct from _user_id
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  SELECT secret_encrypted INTO _enc FROM public.user_2fa_settings WHERE user_id = _user_id LIMIT 1;
  IF _enc IS NULL THEN RETURN NULL; END IF;
  _key := COALESCE(current_setting('app.totp_master_key', true), '');
  IF _key = '' THEN
    _key := encode(digest('lovable_totp_v1_' || current_database(), 'sha256'), 'hex');
  END IF;
  RETURN pgp_sym_decrypt(_enc, _key);
END $function$;
