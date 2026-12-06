-- د-5: رصيد العميل قبل/بعد يتحسب وقت العرض، والقرار: الرصيد = الفواتير المعتمدة − الدفعات المرتبطة بفواتير معتمدة.
-- الدفعات اللي على مستندات غير معتمدة تظهر كسطر منفصل وبره الرصيد، فمفيش أرصدة سالبة من سبب إدخال.
-- مفيش عمود جديد ومفيش كتابة: كل الأرقام بتتحسب من المستندات لحظة القراءة.

CREATE OR REPLACE FUNCTION public.get_customer_balance_at(_customer_id uuid, _at timestamptz DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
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
END $function$;

DROP FUNCTION IF EXISTS public.get_customer_statement(uuid, date, date);

CREATE FUNCTION public.get_customer_statement(_customer_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric,
               running_balance numeric, balance_before numeric, balance_after numeric, in_balance boolean, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.customers t
                  WHERE t.id = _customer_id AND t.tenant_id = public.get_current_tenant()) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  RETURN QUERY
  WITH opening AS (
    SELECT COALESCE(c.opening_balance, 0)::numeric AS v FROM public.customers c WHERE c.id = _customer_id
  ),
  all_entries AS (
    -- الفواتير المعتمدة (مدين)
    SELECT i.created_at AS entry_date, 'فاتورة'::text AS entry_type, i.invoice_number::text AS reference,
           i.total_amount AS debit, 0::numeric AS credit, 1 AS sort_rank, true AS in_balance,
           CASE i.payment_status WHEN 'paid' THEN 'مسدد' WHEN 'partial' THEN 'جزئي' ELSE 'معلق' END AS status
      FROM public.invoices i
     WHERE i.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND public.is_approved_invoice(i.status, i.approval_status)

    UNION ALL

    -- الدفعات المرتبطة بفواتير معتمدة (دائن، داخل الرصيد)
    SELECT p.payment_date::timestamptz, 'دفعة'::text, p.payment_number::text,
           0::numeric, p.amount, 2, true, 'مسدد'::text
      FROM public.payments p
      JOIN public.invoices i ON i.id = p.invoice_id
     WHERE p.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND public.is_approved_invoice(i.status, i.approval_status)

    UNION ALL

    -- إشعارات الدائن (دائن)
    SELECT cn.created_at, 'مرتجع'::text, cn.credit_note_number::text,
           0::numeric, cn.amount, 3, true,
           CASE cn.status WHEN 'approved' THEN 'معتمد' ELSE 'معلق' END
      FROM public.credit_notes cn
     WHERE cn.customer_id = _customer_id AND cn.status <> 'cancelled'

    UNION ALL

    -- الدفعات على مستندات غير معتمدة: سطر واحد مجمّع، بره الرصيد
    SELECT MAX(p.payment_date)::timestamptz, 'دفعات على مستندات غير معتمدة'::text,
           (COUNT(*)::text || ' دفعة')::text, 0::numeric, SUM(p.amount), 4, false, 'خارج الرصيد'::text
      FROM public.payments p
      JOIN public.invoices i ON i.id = p.invoice_id
     WHERE p.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND NOT public.is_approved_invoice(i.status, i.approval_status)
    HAVING COUNT(*) > 0
  ),
  filtered AS (
    SELECT ae.* FROM all_entries ae
     WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
       AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
  ),
  ordered AS (
    SELECT f.*, ROW_NUMBER() OVER (ORDER BY f.entry_date ASC, f.sort_rank ASC, f.reference ASC) AS seq
      FROM filtered f
  ),
  running AS (
    SELECT o.*,
           (SELECT v FROM opening)
             + COALESCE(SUM(CASE WHEN o.in_balance THEN o.debit - o.credit ELSE 0 END)
                        OVER (ORDER BY o.seq ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) AS after_bal,
           (SELECT v FROM opening)
             + COALESCE(SUM(CASE WHEN o.in_balance THEN o.debit - o.credit ELSE 0 END)
                        OVER (ORDER BY o.seq ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS before_bal
      FROM ordered o
  )
  SELECT r.entry_date, r.entry_type, r.reference, r.debit, r.credit,
         r.after_bal, r.before_bal, r.after_bal, r.in_balance, r.status
    FROM running r
   ORDER BY r.seq;
END;
$function$;

-- الكاش يتحسب بنفس القاعدة الجديدة عشان ما يبقاش فيه فرق بين القوايم والكشف.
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
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                    WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                     JOIN public.invoices i ON i.id = p.invoice_id
                    WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                    WHERE n.customer_id = c.id AND n.status = 'confirmed'),0)
    INTO v FROM public.customers c WHERE c.id = p_customer_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.customers SET current_balance = v WHERE id = p_customer_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $function$;

-- فحص الفروق لازم يقرا بنفس القاعدة الجديدة، وإلا هيبلّغ فروق وهمية.
CREATE OR REPLACE FUNCTION public.get_customer_balance_discrepancies()
 RETURNS TABLE(customer_id uuid, customer_name text, opening_balance numeric, invoiced_total numeric, paid_total numeric, credit_notes_total numeric, expected_balance numeric, recorded_balance numeric, discrepancy numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT x.*, x.expected_balance - x.recorded_balance FROM (
    SELECT c.id, c.name, c.opening_balance,
      COALESCE((SELECT SUM(i.total_amount) FROM invoices i
                 WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)),0),
      COALESCE((SELECT SUM(p.amount) FROM payments p
                  JOIN invoices i ON i.id = p.invoice_id
                 WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)),0),
      COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.opening_balance
        + COALESCE((SELECT SUM(i.total_amount) FROM invoices i
                     WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                       AND public.is_approved_invoice(i.status, i.approval_status)),0)
        - COALESCE((SELECT SUM(p.amount) FROM payments p
                      JOIN invoices i ON i.id = p.invoice_id
                     WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                       AND public.is_approved_invoice(i.status, i.approval_status)),0)
        - COALESCE((SELECT SUM(n.amount) FROM credit_notes n WHERE n.customer_id = c.id AND n.status = 'confirmed'),0),
      c.current_balance
    FROM customers c) x(id, name, opening_balance, invoiced_total, paid_total, credit_notes_total, expected_balance, recorded_balance)
  WHERE abs(x.expected_balance - x.recorded_balance) > 0.005;
$function$;
