begin;
\echo fixture posted invoice, balance before
select 'before', i.total_amount, i.status, i.paid_amount, c.current_balance from invoices i join customers c on c.id=i.customer_id where i.id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
CREATE OR REPLACE FUNCTION public.void_invoice(_invoice_id uuid, _reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _inv record;
  _orig_journal record;
  _new_journal_id uuid;
  _new_journal_no text;
  _period_id uuid;
  _line record;
  _ln int := 1;
  _tenant uuid;
BEGIN
  PERFORM set_config('app.writer', 'void_invoice', true);
  SELECT * INTO _inv FROM public.invoices WHERE id = _invoice_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found';
  END IF;
  _tenant := _inv.tenant_id;

  -- FIX-034: the function is SECURITY DEFINER, so it reads the invoice regardless of
  -- RLS. Without these two checks any signed-in member of any company who knew an id
  -- could void another company's invoice. Service-role callers (auth.uid() is null) keep
  -- working, and the dispatcher path is unaffected.
  IF auth.uid() IS NOT NULL THEN
    IF _tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND';
    END IF;
    IF NOT public.check_section_permission(auth.uid(), 'invoices', 'delete') THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: voiding an invoice needs invoices delete'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF _inv.status = 'cancelled' THEN
    RAISE EXCEPTION 'Invoice already cancelled';
  END IF;

  IF _inv.paid_amount > 0 THEN
    RAISE EXCEPTION 'Cannot void invoice with payments. Refund payments first.';
  END IF;

  -- Find original journal
  SELECT * INTO _orig_journal
  FROM public.journals
  WHERE source_type = 'invoice' AND source_id = _invoice_id
    AND tenant_id = _tenant
  ORDER BY created_at ASC
  LIMIT 1;

  -- Find current open period for the void date (today)
  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id = _tenant
    AND CURRENT_DATE BETWEEN start_date AND end_date
    AND COALESCE(is_closed, false) = false
  LIMIT 1;

  IF _period_id IS NULL THEN
    RAISE EXCEPTION 'No open fiscal period for today';
  END IF;

  -- If a journal exists, create a reversing journal
  IF _orig_journal.id IS NOT NULL THEN
    _new_journal_no := 'REV-' || to_char(now(), 'YYYYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);

    INSERT INTO public.journals (
      tenant_id, journal_number, journal_date, description,
      fiscal_period_id, source_type, source_id, is_posted, posted_at,
      total_debit, total_credit, created_by
    ) VALUES (
      _tenant, _new_journal_no, CURRENT_DATE,
      'إلغاء الفاتورة ' || _inv.invoice_number || COALESCE(' — ' || _reason, ''),
      _period_id, 'invoice_void', _invoice_id, true, now(),
      _orig_journal.total_credit, _orig_journal.total_debit,
      auth.uid()
    ) RETURNING id INTO _new_journal_id;

    -- Reverse each line (swap debit and credit)
    FOR _line IN
      SELECT account_id, debit_amount, credit_amount, memo
      FROM public.journal_entries
      WHERE journal_id = _orig_journal.id
      ORDER BY line_number
    LOOP
      INSERT INTO public.journal_entries (
        tenant_id, journal_id, line_number, account_id,
        debit_amount, credit_amount, memo
      ) VALUES (
        _tenant, _new_journal_id, _ln, _line.account_id,
        COALESCE(_line.credit_amount, 0), COALESCE(_line.debit_amount, 0),
        'عكس: ' || COALESCE(_line.memo, '')
      );
      _ln := _ln + 1;
    END LOOP;
  END IF;

  -- Update invoice status
  UPDATE public.invoices
  SET status = 'cancelled',
      rejection_reason = COALESCE(_reason, rejection_reason),
      updated_at = now()
  WHERE id = _invoice_id;

  -- FIX-093: voiding must take the invoice out of the customer's balance in the same transaction.
  -- The balance trigger only follows total_amount changes and deletes; a status change leaves it untouched (measured 2026-12-04 14:35).
  -- The reversing journal above touches the ledger only (this function never referenced current_balance before).
  -- Invoices with payments are still refused earlier (paid_amount > 0), so no payment is reversed here.
  IF _inv.customer_id IS NOT NULL AND COALESCE(_inv.total_amount, 0) <> 0 THEN
    UPDATE public.customers
       SET current_balance = COALESCE(current_balance, 0) - _inv.total_amount
     WHERE id = _inv.customer_id AND tenant_id = _tenant;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', _invoice_id,
    'reversing_journal_id', _new_journal_id,
    'reversing_journal_number', _new_journal_no
  );
END;
$function$;
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true) is not null as x;
set local role authenticated;
select 'void posted fixture', public.void_invoice('e1e3047f-a687-4d34-b3bf-ef9106c9289b','ZZ-CTRL test')->>'success';
reset role;
select 'after', i.status, c.current_balance from invoices i join customers c on c.id=i.customer_id where i.id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
savepoint s;
set local role authenticated;
select 'second void (expect error)'; select public.void_invoice('e1e3047f-a687-4d34-b3bf-ef9106c9289b');
rollback to s;
reset role;
\echo plain pending invoice 1000 with no journal
insert into customers(tenant_id,name) values ('a0000000-0000-0000-0000-000000000001','ZZ-CTRL-v');
insert into invoices(tenant_id,invoice_number,customer_id,status,payment_status,subtotal,total_amount,paid_amount) select tenant_id,'ZZ-CTRL-V1',id,'pending','pending',1000,1000,0 from customers where name='ZZ-CTRL-v';
select 'new invoice balance', current_balance from customers where name='ZZ-CTRL-v';
set local role authenticated;
select 'void pending 1000', public.void_invoice((select id from invoices where invoice_number='ZZ-CTRL-V1'))->>'success';
reset role;
select 'balance after void', current_balance from customers where name='ZZ-CTRL-v';
insert into invoices(tenant_id,invoice_number,customer_id,status,payment_status,subtotal,total_amount,paid_amount) select tenant_id,'ZZ-CTRL-V2',id,'pending','partial',500,500,100 from customers where name='ZZ-CTRL-v';
savepoint p; set local role authenticated; select 'with payment (expect refusal)'; select public.void_invoice((select id from invoices where invoice_number='ZZ-CTRL-V2')); rollback to p; reset role;
select 'balance after refusal', current_balance from customers where name='ZZ-CTRL-v';
rollback;
select 'left', count(*) from customers where name='ZZ-CTRL-v';
