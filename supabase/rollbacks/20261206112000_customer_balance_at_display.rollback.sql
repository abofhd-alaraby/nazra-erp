-- رجوع د-5: حذف الدوال الجديدة واسترجاع الأجسام القديمة زي ما كانت قبل 20261206112000

DROP FUNCTION IF EXISTS public.get_customer_balance_at(uuid, timestamptz);
DROP FUNCTION IF EXISTS public.get_customer_statement(uuid, date, date);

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

CREATE OR REPLACE FUNCTION public.recompute_customer_balance(p_customer_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
BEGIN
  IF p_customer_id IS NULL THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT c.opening_balance
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p WHERE p.customer_id = c.id),0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0)
    INTO v FROM public.customers c WHERE c.id = p_customer_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.customers SET current_balance = v WHERE id = p_customer_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $function$;

CREATE OR REPLACE FUNCTION public.get_customer_balance_discrepancies()
 RETURNS TABLE(customer_id uuid, customer_name text, opening_balance numeric, invoiced_total numeric, paid_total numeric, credit_notes_total numeric, expected_balance numeric, recorded_balance numeric, discrepancy numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT x.*, x.expected_balance - x.recorded_balance FROM (
    SELECT c.id, c.name, c.opening_balance,
      COALESCE((SELECT SUM(i.total_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0),
      COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.customer_id = c.id),0),
      COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.opening_balance
        + COALESCE((SELECT SUM(i.total_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status <> 'cancelled'),0)
        - COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.customer_id = c.id),0)
        - COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.current_balance
    FROM customers c) x(id, name, opening_balance, invoiced_total, paid_total, credit_notes_total, expected_balance, recorded_balance)
  WHERE abs(x.expected_balance - x.recorded_balance) > 0.005;
$function$;
