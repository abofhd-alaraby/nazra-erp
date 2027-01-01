CREATE OR REPLACE FUNCTION public.recompute_invoice_paid_amount(_invoice_id uuid, _row_tenant uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_total  numeric;
  v_tenant uuid;
  v_paid   numeric;
  v_status public.payment_status;
begin
  if _invoice_id is null then
    return;
  end if;

  select i.total_amount, i.tenant_id into v_total, v_tenant
    from public.invoices i where i.id = _invoice_id;
  if not found then
    return;
  end if;

  -- the row that fired the trigger must belong to the invoice's tenant: the update below runs as
  -- definer and would otherwise bypass RLS on invoices.
  if _row_tenant is not null and v_tenant is distinct from _row_tenant then
    raise exception 'PAYMENT_INVOICE_TENANT_MISMATCH'
      using errcode = '42501',
            detail = 'row tenant ' || _row_tenant || ' vs invoice tenant ' || v_tenant;
  end if;

  select coalesce(sum(p.amount), 0) into v_paid
    from public.payments p where p.invoice_id = _invoice_id and p.status = 'active';

  select v_paid + coalesce(sum(c.amount), 0) into v_paid
    from public.credit_notes c
   where c.invoice_id = _invoice_id and c.status = 'confirmed';

  -- the cap the credit-note code already applied: never show more paid than the invoice total
  if v_total is not null then
    v_paid := least(v_total, v_paid);
  end if;

  v_status := case
                when v_total is not null and v_paid >= v_total then 'paid'::public.payment_status
                when v_paid > 0 then 'partial'::public.payment_status
                else 'pending'::public.payment_status
              end;

  -- the only writer: the BEFORE UPDATE guard on public.invoices lets a write through when this
  -- flag is set, and neutralises every other writer. The flag is transaction-local.
  -- It is cleared on the way out of the UPDATE on both paths: normally, and in an exception
  -- handler - a caller that catches the error must not be left holding an open flag.
  perform set_config('app.paid_writer', '1', true);

  begin
    update public.invoices i
       set paid_amount = v_paid,
           payment_status = v_status
     where i.id = _invoice_id
       and (i.paid_amount is distinct from v_paid or i.payment_status is distinct from v_status);
  exception
    when others then
      perform set_config('app.paid_writer', '0', true);
      raise;
  end;

  perform set_config('app.paid_writer', '0', true);
end;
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
       + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                    WHERE i.customer_id = c.id AND i.status <> 'cancelled'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                     JOIN public.invoices i ON i.id = p.invoice_id
                    WHERE p.customer_id = c.id AND i.status <> 'cancelled'
                      AND p.status = 'active'
                      AND public.is_approved_invoice(i.status, i.approval_status)),0)
       - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                    WHERE n.customer_id = c.id AND n.status = 'confirmed'),0)
    INTO v FROM public.customers c WHERE c.id = p_customer_id;
  PERFORM set_config('app.balance_writer','1',true);
  UPDATE public.customers SET current_balance = v WHERE id = p_customer_id AND current_balance IS DISTINCT FROM v;
  PERFORM set_config('app.balance_writer','',true);
  RETURN v;
END $function$;
