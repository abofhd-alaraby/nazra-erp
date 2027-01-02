-- دليل مساعد: التعريفات اللي اتساق الدفعة والفاتورة والقيد بيعتمد عليها.
-- مقروءة من المنشورة بجلسة default_transaction_read_only = on · ٢ يناير ٢٠٢٧ ٠٧:٢٦ UTC.
-- البصمة بتثبت هوية الجسم، مش المالك ولا المنح — المنح تحت، من pg_proc.proacl.

-- ===== TRIGGERS =====
trg_sync_invoice_paid_amount ON payments
CREATE TRIGGER trg_sync_invoice_paid_amount AFTER INSERT OR DELETE OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION sync_invoice_paid_amount_from_payments()

zzz_guard_invoice_paid_amount ON invoices
CREATE TRIGGER zzz_guard_invoice_paid_amount BEFORE UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION guard_invoice_paid_amount_writer()


-- ===== FUNCTIONS =====
guard_invoice_paid_amount_writer
CREATE OR REPLACE FUNCTION public.guard_invoice_paid_amount_writer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF current_setting('app.paid_writer', true) = '1' THEN
    RETURN NEW;
  END IF;

  IF NEW.paid_amount IS DISTINCT FROM OLD.paid_amount
     OR NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    NEW.paid_amount := OLD.paid_amount;
    NEW.payment_status := OLD.payment_status;
    RAISE NOTICE 'PAID_AMOUNT_WRITE_BLOCKED: paid_amount and payment_status are written by public.recompute_invoice_paid_amount only; the values in this statement were ignored';
  END IF;

  RETURN NEW;
END;
$function$


recompute_invoice_paid_amount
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
$function$


sync_invoice_paid_amount_from_payments
CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_payments()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_invoice    uuid;
  v_new_id     uuid;
  v_old_id     uuid;
  v_new_tenant uuid;
  v_old_tenant uuid;
  v_row_tenant uuid;
begin
  if tg_op <> 'DELETE' then
    v_new_id     := new.invoice_id;
    v_new_tenant := new.tenant_id;
  end if;
  if tg_op <> 'INSERT' then
    v_old_id     := old.invoice_id;
    v_old_tenant := old.tenant_id;
  end if;

  for v_invoice in
    select distinct x from unnest(array[v_new_id, v_old_id]) as t(x) where x is not null
  loop
    v_row_tenant := case when v_invoice = v_new_id then v_new_tenant else v_old_tenant end;
    perform public.recompute_invoice_paid_amount(v_invoice, v_row_tenant);
  end loop;

  return null;
end;
$function$


-- ===== OWNER / ACL / CONFIG =====
                proname                 |  owner   |                                  acl                                   |           config            |             body_md5             | body_len 
----------------------------------------+----------+------------------------------------------------------------------------+-----------------------------+----------------------------------+----------
 guard_invoice_paid_amount_writer       | postgres | {postgres=X/postgres,service_role=X/postgres}                          | search_path=public, pg_temp | d78ec5ad5e50913e437286420dd5eb31 |      507
 recompute_invoice_paid_amount          | postgres | {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres} | search_path=public, pg_temp | b50438afdcf9b83d03f142fa67abd9a2 |     2267
 sync_invoice_paid_amount_from_payments | postgres | {postgres=X/postgres,service_role=X/postgres}                          | search_path=public, pg_temp | 9948c2616c436b2c6aedd2fd33838ff8 |      675
(3 rows)

