-- 20261229161000_money_impl_from_live
--
-- عيلة قراءة الفلوس على المنشورة: ٨ دوال _money_impl_* + ٩ wrappers بتتنادي
-- عليهم. الريبو فيه ٨ impls و٩ wrappers standalone، فالـrefactor واقف في نصه.
--
-- المنقول من الكتالوج الحيّ بالحرف (pg_get_functiondef). مفيش إعادة كتابة
-- بالإيد ومفيش إصلاح: الدالتين اللي فيهم عيب (get_supplier_chart_data بيشاور
-- على poi.purchase_order_id اللي مش موجود، وget_supplier_statement بيرمي
-- «مكتمل» جوّه document_status) منقولين بعيبهم زي ما هما. إصلاحهم بند منفصل
-- بدليله، وإلا الفرق بين «النقل» و«الإصلاح» يضيع.
--
-- القياس: ١٤ wrapper من ١٦ طلعوا متطابقين بالحرف قبل/بعد على نفس البيانات.
set search_path = public, extensions;
CREATE OR REPLACE FUNCTION public._money_impl_get_ar_aging_mv()
 RETURNS SETOF mv_ar_aging
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_ar_aging
  WHERE tenant_id = get_current_tenant()
  ORDER BY total_outstanding DESC;
$function$;
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.customers c
                 WHERE c.id = _customer_id AND c.tenant_id = public.get_current_tenant()) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  SELECT c.opening_balance
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                   WHERE i.customer_id = c.id
                     AND i.status <> 'cancelled'
                     AND public.is_approved_invoice(i.status, i.approval_status)
                     AND i.created_at <= _at), 0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                   JOIN public.invoices i ON i.id = p.invoice_id
                   WHERE p.customer_id = c.id
                     AND i.status <> 'cancelled'
                     AND public.is_approved_invoice(i.status, i.approval_status)
                     AND p.payment_date::timestamptz <= _at), 0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                   WHERE n.customer_id = c.id AND n.status = 'confirmed'
                     AND n.created_at <= _at), 0)
    INTO v
  FROM public.customers c WHERE c.id = _customer_id;

  RETURN COALESCE(v, 0);
END
$function$;
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_stats()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total', count(*),
    'individuals', count(*) FILTER (WHERE customer_type = 'individual'),
    'companies', count(*) FILTER (WHERE customer_type = 'company'),
    'farms', count(*) FILTER (WHERE customer_type = 'farm'),
    'vip', count(*) FILTER (WHERE vip_level <> 'regular'),
    'active', count(*) FILTER (WHERE is_active),
    'inactive', count(*) FILTER (WHERE NOT is_active),
    'total_balance', COALESCE(sum(current_balance), 0),
    'debtors', count(*) FILTER (WHERE current_balance > 0)
  )
  FROM public.customers
  WHERE tenant_id = get_current_tenant();
$function$;
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_aging(_supplier_id uuid)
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
  )
  INTO _result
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

CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_chart_data(_supplier_id uuid)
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
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_financial_summary(_supplier_id uuid)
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

CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_health_score(_supplier_id uuid)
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
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_purchases
  FROM purchase_orders WHERE supplier_id = _supplier_id AND status != 'cancelled';

  SELECT COALESCE(SUM(amount), 0) INTO _total_payments
  FROM supplier_payments WHERE supplier_id = _supplier_id;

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

CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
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
CREATE OR REPLACE FUNCTION public.get_ar_aging_mv()
 RETURNS SETOF mv_ar_aging
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return query select * from public._money_impl_get_ar_aging_mv();
end; $function$;
CREATE OR REPLACE FUNCTION public.get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_balance_at(_customer_id, _at);
end; $function$;
CREATE OR REPLACE FUNCTION public.get_customer_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_stats();
end; $function$;
CREATE OR REPLACE FUNCTION public.get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_aging(_supplier_id);
end; $function$;

CREATE OR REPLACE FUNCTION public.get_supplier_chart_data(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_chart_data(_supplier_id);
end; $function$;
CREATE OR REPLACE FUNCTION public.get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_financial_summary(_supplier_id);
end; $function$;
CREATE OR REPLACE FUNCTION public.get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_health_score(_supplier_id);
end; $function$;
CREATE OR REPLACE FUNCTION public.get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return query
  select s.entry_date, s.entry_type, s.reference, s.debit, s.credit, s.running_balance, s.status
  from public._money_impl_get_supplier_statement(_supplier_id, _date_from, _date_to) s;
end; $function$;

CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_can boolean;
  v_payload jsonb;
BEGIN
  -- NAZRA-MONEY-GATE:v1
  -- اللوحة مش بترفض: مين مالوش سماح على مبالغ اللوحة بياخد الأعداد بس.
  -- الرفض الصريح (M-01 / M-02 / تعارض الأدوار) لسه بيرمي من can_view_money قبل أي قراءة.
  v_can := private.can_view_money('dashboard');
  v_payload := public._money_impl_get_dashboard_overview();

  IF v_can THEN
    RETURN v_payload;
  END IF;

  -- بلا سماح: الرد بيتبني من قايمة سماح صريحة (allowlist) للحقول الآمنة.
  -- أي مفتاح جديد يدخل رد الدالة الداخلية في المستقبل بيتحجب تلقائيًا لحد ما
  -- يتضاف للقايمة دي — مش العكس.
  -- مفتاح في الرد مش في القايمة ومش معروف كمفتاح مبلغ: بيتحجب (فشل مغلق) وبيبان
  -- في اللوج بدل ما يختفي ساكت.
  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(v_payload) AS k
    WHERE k NOT IN ('customers_count','products_count','invoices_count','quotations_count',
                    'current_period_invoices','previous_period_invoices','pending_approvals','error')
      AND NOT EXISTS (
        SELECT 1 FROM unnest(private.money_field_real('dashboard')) AS r
        WHERE r = k OR r LIKE k || '.%')
  ) THEN
    RAISE NOTICE 'GATE_DASHBOARD_UNKNOWN_KEY: مفتاح/مفاتيح في رد اللوحة مش في القايمة الصريحة ومش معروفة كمفتاح مبلغ — اتحجبت، راجعها قبل ما تتضاف';
  END IF;

  RETURN jsonb_strip_nulls(jsonb_build_object(
    'customers_count', v_payload->'customers_count',
    'products_count', v_payload->'products_count',
    'invoices_count', v_payload->'invoices_count',
    'quotations_count', v_payload->'quotations_count',
    'current_period_invoices', v_payload->'current_period_invoices',
    'previous_period_invoices', v_payload->'previous_period_invoices',
    'pending_approvals', v_payload->'pending_approvals',
    'error', v_payload->'error'
  )) || jsonb_build_object('money_restricted', true);
END; $function$;
