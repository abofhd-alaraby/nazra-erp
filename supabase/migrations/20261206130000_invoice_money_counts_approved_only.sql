-- 20261206130000_invoice_money_counts_approved_only
--
-- Money figures count approved invoices only: an invoice enters a sum only when
-- public.is_approved_invoice(status, approval_status) is true, i.e.
-- approval_status = 'approved' AND status <> 'cancelled'.
--
-- This is the DB half of the P0 change; the client half lives in
-- src/lib/queries/invoiceFilters.ts and applies the same rule to every query
-- that feeds a sales, receivables or balance figure.
--
-- What changes here:
--   1. update_customer_cached_stats(): customers.total_purchases_cached
--      (shown as "المشتريات" in the customer list and card) stops summing drafts.
--      invoice_count_cached keeps counting every invoice, drafts included,
--      because it describes the customer's invoices, not money.
--   2. reverse_invoice_on_delete(): subtracts from total_purchases_cached only
--      when the deleted invoice was counted, so the cached value stays exact.
--   3. get_customer_health_score(): _total_invoiced (and the total_outstanding
--      derived from it) stops summing drafts.
--
-- Not applied to any database. Applying it needs approval, and so does the
-- one-time backfill of customers.total_purchases_cached, which lives in the
-- separate file 20261206130000_invoice_money_counts_approved_only.backfill.sql
-- because it writes stored numbers.

CREATE OR REPLACE FUNCTION public.update_customer_cached_stats()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _customer_id UUID;
BEGIN
  _customer_id := COALESCE(NEW.customer_id, OLD.customer_id);

  UPDATE customers SET
    total_purchases_cached = COALESCE((
      SELECT SUM(total_amount) FROM invoices
       WHERE customer_id = _customer_id
         AND public.is_approved_invoice(status, approval_status)
    ), 0),
    invoice_count_cached = COALESCE((
      SELECT COUNT(*) FROM invoices WHERE customer_id = _customer_id
    ), 0),
    last_activity_at = COALESCE((
      SELECT MAX(created_at) FROM invoices WHERE customer_id = _customer_id
    ), customers.last_activity_at)
  WHERE id = _customer_id;

  RETURN COALESCE(NEW, OLD);
END;
$function$;

CREATE OR REPLACE FUNCTION public.reverse_invoice_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE customers SET
    total_purchases_cached = GREATEST(0, COALESCE(total_purchases_cached, 0) -
      CASE WHEN public.is_approved_invoice(OLD.status, OLD.approval_status) THEN OLD.total_amount ELSE 0 END),
    invoice_count_cached = GREATEST(0, COALESCE(invoice_count_cached, 0) - 1)
  WHERE id = OLD.customer_id;

  RETURN OLD;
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
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_invoiced FROM invoices
   WHERE customer_id = _customer_id
     AND public.is_approved_invoice(status, approval_status);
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
    AND public.is_approved_invoice(status, approval_status)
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
    AND public.is_approved_invoice(status, approval_status)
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
