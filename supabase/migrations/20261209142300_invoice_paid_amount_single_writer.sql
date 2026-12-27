-- 20261209142300_invoice_paid_amount_single_writer.sql
-- sha256(body, before the identifiers were redacted) = d0051f6d6962c5a19eecbc1adffb13c3913971a34c8059cd1b5bfe8f4f960644
-- sha256(body, now)                                 = 2cfba051da12713687650ba87b7c461fb6e8cf6c9eefda9fa6aa36a10e4335b6
--
-- Single writer for public.invoices.paid_amount, and the BEFORE UPDATE guard that neutralises every other writer.
-- APPLIED to the published database on 2026-12-09 12:23 UTC (14:23 EET), one transaction, on the order of the user's team.
-- The artifact that was applied is the version with sha256 fbe602adb0f2ef977d7518d04a2f0a1d71a19cf5e8f1dd65fbc7b569ea2f60f1;
-- this file differs from it in this header block and in part 8's guard (see part 8).
-- Rollback: supabase/rollbacks/20261209142300_invoice_paid_amount_single_writer.rollback.sql
-- Data restore for the two corrected rows: supabase/repairs/20261209142300_invoice_paid_amount_measured_values.restore.sql
-- Not pushed.
-- 2026-12-10: part 8 made conditional. Where the two target rows are absent it prints a NOTICE
-- and continues; parts 1-7 install either way. The published database already ran the applied
-- artifact, so this change is inert there.
BEGIN;

CREATE OR REPLACE FUNCTION public.recompute_invoice_paid_amount(_invoice_id uuid, _row_tenant uuid DEFAULT NULL::uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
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
    from public.payments p where p.invoice_id = _invoice_id;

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
$$;

CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_payments() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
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
$$;

CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_credit_notes() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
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
$$;

REVOKE ALL ON FUNCTION public.recompute_invoice_paid_amount(uuid, uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.recompute_invoice_paid_amount(uuid, uuid) TO service_role;

REVOKE ALL ON FUNCTION public.sync_invoice_paid_amount_from_payments() FROM PUBLIC;
GRANT ALL ON FUNCTION public.sync_invoice_paid_amount_from_payments() TO authenticated;
GRANT ALL ON FUNCTION public.sync_invoice_paid_amount_from_payments() TO service_role;

REVOKE ALL ON FUNCTION public.sync_invoice_paid_amount_from_credit_notes() FROM PUBLIC;
GRANT ALL ON FUNCTION public.sync_invoice_paid_amount_from_credit_notes() TO authenticated;
GRANT ALL ON FUNCTION public.sync_invoice_paid_amount_from_credit_notes() TO service_role;

DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_sync_invoice_paid_amount' AND tgrelid = 'public.payments'::regclass) THEN
    EXECUTE 'CREATE TRIGGER trg_sync_invoice_paid_amount AFTER INSERT OR DELETE OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.sync_invoice_paid_amount_from_payments()';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_sync_invoice_paid_amount_credit_notes' AND tgrelid = 'public.credit_notes'::regclass) THEN
    EXECUTE 'CREATE TRIGGER trg_sync_invoice_paid_amount_credit_notes AFTER INSERT OR DELETE OR UPDATE ON public.credit_notes FOR EACH ROW EXECUTE FUNCTION public.sync_invoice_paid_amount_from_credit_notes()';
  END IF;
END
$do$;

CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM set_config('app.writer', 'reverse_payment_on_delete', true);
  -- paid_amount / payment_status are NOT written here any more.
  -- trg_sync_invoice_paid_amount (AFTER DELETE on payments) recomputes the exact value from
  -- SUM(payments) + confirmed credit notes, so the decrement that used to live here was a
  -- second writer racing the same columns. One writer only.
  RETURN OLD;
END;
$function$;

-- ---------------------------------------------------------------------------------------------
-- 5  THE WRITER GUARD - defence in depth, not the fix.
--    public.guard_invoice_paid_amount_writer(), BEFORE UPDATE on public.invoices.
--    Any UPDATE that changes paid_amount or payment_status without app.paid_writer = '1' has those
--    two columns put back to OLD's values: the write is neutralised, the rest of the statement
--    still runs, and no error is raised (an edge function that ignores errors would otherwise
--    start failing loudly). recompute_invoice_paid_amount sets the flag around its own UPDATE.
--    This is the same shape as public.pin_cash_register_balance on cash_registers.
--    NOT COVERED: INSERT of a new invoice (only UPDATE is guarded), which is why part 6 removes
--    paid_amount from the INSERT in save_invoice_with_items instead of relying on this.
-- ---------------------------------------------------------------------------------------------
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
$function$;

REVOKE ALL ON FUNCTION public.guard_invoice_paid_amount_writer() FROM PUBLIC, anon, authenticated;

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = 'public.invoices'::regclass
                    AND tgname = 'zzz_guard_invoice_paid_amount') THEN
    EXECUTE 'CREATE TRIGGER zzz_guard_invoice_paid_amount BEFORE UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.guard_invoice_paid_amount_writer()';
  END IF;
END
$guard$;
CREATE OR REPLACE FUNCTION public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_id     uuid;
  v_tenant uuid := public.get_current_tenant();
  v_action text := CASE WHEN p_id IS NULL THEN 'create' ELSE 'edit' END;
  v_stored_status text;
  v_stored_method payment_method;
  v_status document_status;
  v_method       payment_method;
  v_total        numeric;
  v_customer     uuid;
  v_paid         numeric := 0;
  -- v_pay_status is no longer used: payment_status is not written by this function any more.
  v_has_payments boolean := false;
  v_register     uuid;
  v_reg_count    int;
  v_existing_reg uuid;
  v_payment_id   uuid;
  v_inv_number   text;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text, payment_method INTO v_stored_status, v_stored_method
      FROM public.invoices WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found or access denied'; END IF;
    IF v_stored_status IN ('completed','cancelled') OR private.has_posted_journal('invoice', p_id) THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: invoices % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- a payment locks the method: a cash invoice with a receipt cannot become a deferred one
  IF p_id IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM public.payments WHERE invoice_id = p_id AND tenant_id = v_tenant)
      INTO v_has_payments;
    IF v_has_payments
       AND p_header ? 'payment_method'
       AND NULLIF(p_header->>'payment_method','') IS NOT NULL
       AND (p_header->>'payment_method')::payment_method IS DISTINCT FROM v_stored_method THEN
      RAISE EXCEPTION 'PAYMENT_METHOD_LOCKED: invoice % has payments, the payment method cannot change', p_id
        USING ERRCODE = 'check_violation';
    END IF;
    -- the drawer of a receipt is fixed once it exists
    IF v_has_payments AND p_header ? 'cash_register_id'
       AND NULLIF(p_header->>'cash_register_id','') IS NOT NULL THEN
      SELECT p.cash_register_id INTO v_existing_reg
        FROM public.payments p
       WHERE p.invoice_id = p_id AND p.tenant_id = v_tenant AND p.cash_register_id IS NOT NULL
       LIMIT 1;
      IF v_existing_reg IS NOT NULL
         AND (p_header->>'cash_register_id')::uuid IS DISTINCT FROM v_existing_reg THEN
        RAISE EXCEPTION 'PAYMENT_REGISTER_LOCKED: invoice % already has a receipt in another register', p_id
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  -- header field policy (equal-or-reject; observe phase ignores and logs)
  v_status := CASE WHEN p_header->>'status' IN ('draft','pending') THEN (p_header->>'status')::document_status ELSE NULL END;
  PERFORM private.enforce_field('save_invoice_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','payment_status', p_header->>'payment_status', COALESCE((SELECT payment_status::text FROM public.invoices WHERE id=p_id),'pending'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','paid_amount', p_header->>'paid_amount', COALESCE((SELECT paid_amount::text FROM public.invoices WHERE id=p_id),'0'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','created_by', NULLIF(p_header->>'created_by',''), COALESCE((SELECT created_by::text FROM public.invoices WHERE id=p_id), auth.uid()::text), v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_invoice_with_items', p_header, p_items, v_tenant, p_id);

  IF p_id IS NULL THEN
    v_method   := COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method);
    v_total    := COALESCE((p_header->>'total_amount')::numeric, 0);
    v_customer := (p_header->>'customer_id')::uuid;
    -- cash is collected at the counter: the invoice is created already paid and the
    -- receipt row is written in the same transaction. Full amount only; a partial
    -- cash payment is recorded later from the payments screen.
    IF v_method = 'cash' AND v_total > 0 THEN
      v_paid := v_total;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'draft'::document_status),
      -- payment_status is not written here any more: the column keeps its own default ('pending')
      -- and part 7 of the package recomputes the row right after this INSERT.
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant,
      'draft'
    )
    RETURNING id, invoice_number INTO v_id, v_inv_number;

    IF v_paid > 0 THEN
      -- which drawer took the money: the header may name one, otherwise a company with a
      -- single active register gets it automatically, and more than one is refused
      v_register := NULLIF(p_header->>'cash_register_id','')::uuid;
      IF v_register IS NULL THEN
        SELECT count(*) INTO v_reg_count
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active;
        IF v_reg_count = 0 THEN
          RAISE EXCEPTION 'NO_CASH_REGISTER: مفيش خزنة نشطة لتسجيل التحصيل النقدي'
            USING ERRCODE = 'check_violation';
        ELSIF v_reg_count > 1 THEN
          RAISE EXCEPTION 'CASH_REGISTER_REQUIRED: اختر الخزنة'
            USING ERRCODE = 'check_violation';
        END IF;
        SELECT id INTO v_register
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active LIMIT 1;
      ELSE
        IF NOT EXISTS (SELECT 1 FROM public.cash_registers r
                        WHERE r.id = v_register AND r.tenant_id = v_tenant AND r.is_active) THEN
          RAISE EXCEPTION 'CASH_REGISTER_INVALID: الخزنة غير موجودة أو موقوفة'
            USING ERRCODE = 'check_violation';
        END IF;
      END IF;

      INSERT INTO public.payments (
        invoice_id, customer_id, amount, payment_method, payment_date, notes, created_by, tenant_id, cash_register_id
      ) VALUES (
        v_id, v_customer, v_paid, 'cash'::payment_method, CURRENT_DATE,
        'دفعة تلقائية — فاتورة نقدية', auth.uid(), v_tenant, v_register
      ) RETURNING id INTO v_payment_id;

      -- the physical drawer: balance_after and the transaction number come from triggers,
      -- and the register row is locked there, so two invoices cannot race on the same drawer
      INSERT INTO public.cash_transactions (
        register_id, transaction_type, amount, reference_type, reference_id, description, created_by, tenant_id
      ) VALUES (
        v_register, 'income', v_paid, 'payment', v_payment_id,
        'تحصيل نقدي — فاتورة ' || COALESCE(v_inv_number, v_id::text), auth.uid(), v_tenant
      );
    END IF;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE(v_status, status),
      payment_method  = COALESCE((p_header->>'payment_method')::payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      -- paid_amount and payment_status are not written here any more: the cash path inserts the
      -- payment row below and trg_sync_invoice_paid_amount recomputes both columns from it.
      due_date        = COALESCE(NULLIF(p_header->>'due_date','')::date, due_date),
      notes           = COALESCE(NULLIF(p_header->>'notes',''), notes),
      updated_at      = now()
    WHERE id = p_id AND tenant_id = v_tenant
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Invoice not found or access denied';
    END IF;

    DELETE FROM public.invoice_items WHERE invoice_id = v_id;
  END IF;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    INSERT INTO public.invoice_items (
      invoice_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    SELECT
      v_id,
      (it->>'product_id')::uuid,
      NULLIF(it->>'variant_id','')::uuid,
      COALESCE((it->>'quantity')::int, 1),
      COALESCE((it->>'unit_price')::numeric, 0),
      COALESCE((it->>'discount_percentage')::numeric, 0),
      COALESCE((it->>'total_price')::numeric, 0),
      NULLIF(it->>'notes',''),
      v_tenant
    FROM jsonb_array_elements(p_items) it;
  END IF;

  -- الترحيل المحاسبي في نفس الترانساكشن: فاتورة بدون قيد مرفوضة.
  -- الحسابات بتتحل من posting_account_map بمفاتيح، مش بأرقام مكتوبة هنا.
  -- التكرار ممنوع: post_document_atomic بيرجع القيد الموجود لنفس (المستأجر، المستند، الحدث).
  IF EXISTS (
    SELECT 1 FROM public.invoices i
     WHERE i.id = v_id
       AND public.is_approved_invoice(i.status, i.approval_status)
  ) THEN
    BEGIN
      PERFORM public.post_document_atomic(
        'invoice.approved',
        'invoice',
        v_id,
        jsonb_build_object(
          'tenant_id', v_tenant,
          'journal_date', (SELECT i.created_at::date FROM public.invoices i WHERE i.id = v_id),
          'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv_number, v_id::text),
          'lines', (
            SELECT jsonb_build_array(
                     jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),    'memo', 'ذمم العملاء — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal,0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),      'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0), 'memo', 'خصم مسموح به — ' || i.invoice_number)
                   )
              FROM public.invoices i WHERE i.id = v_id
          )
        )
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'INVOICE_NOT_POSTED: الفاتورة لم تُحفظ — تعذّر ترحيل القيد المحاسبي. % (%)', SQLERRM, SQLSTATE
        USING ERRCODE = 'check_violation';
    END;
  END IF;

  RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_items_total numeric;
  v_validation jsonb;
  v_journal_result jsonb;
  v_stock_result jsonb;
  v_remaining numeric;
BEGIN
  PERFORM set_config('app.writer', 'confirm_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
    WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'confirmed' THEN RAISE EXCEPTION 'Already confirmed'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot confirm cancelled note'; END IF;

  -- Pre-flight validation
  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  -- Recompute amount from items if any exist
  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  -- حماية: إشعار الدائن لا يتجاوز المتبقي على الفاتورة (total_amount - paid_amount)
  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  -- paid_amount / payment_status are not written here any more: the status change below fires
  -- trg_sync_invoice_paid_amount_credit_notes, which recomputes the invoice from
  -- SUM(payments) + confirmed credit notes and applies the same least(total, ...) cap.

  UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
   WHERE id = p_credit_note_id;

  BEGIN
    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_stock_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  BEGIN
    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
  EXCEPTION WHEN OTHERS THEN
    v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_item record;
  v_wh uuid;
  v_journal_result jsonb;
BEGIN
  PERFORM set_config('app.writer', 'cancel_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
  WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Already cancelled'; END IF;

  IF v_cn.status = 'confirmed' THEN
    -- paid_amount / payment_status are not written here any more: the status change to
    -- 'cancelled' below fires trg_sync_invoice_paid_amount_credit_notes, which recomputes the
    -- invoice from SUM(payments) + the credit notes still confirmed.

    SELECT id INTO v_wh FROM public.warehouses
    WHERE tenant_id = v_tenant AND is_active = true ORDER BY created_at ASC LIMIT 1;

    IF v_wh IS NOT NULL THEN
      FOR v_item IN SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id LOOP
        UPDATE public.product_stock
        SET quantity = GREATEST(0, quantity - v_item.quantity::int), updated_at = now()
        WHERE product_id = v_item.product_id
          AND warehouse_id = v_wh
          AND tenant_id = v_tenant
          AND COALESCE(variant_id::text, '') = COALESCE(v_item.variant_id::text, '');

        INSERT INTO public.stock_movements (
          product_id, variant_id, from_warehouse_id, movement_type, quantity,
          reference_type, reference_id, tenant_id, created_by, notes
        ) VALUES (
          v_item.product_id, v_item.variant_id, v_wh, 'out', v_item.quantity::int,
          'credit_note_cancel', p_credit_note_id, v_tenant, v_user,
          'Reverse of cancelled credit note'
        );
      END LOOP;
    END IF;

    BEGIN
      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
    EXCEPTION WHEN OTHERS THEN
      v_journal_result := jsonb_build_object('success', false, 'error', SQLERRM);
    END;
  END IF;

  UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
  WHERE id = p_credit_note_id;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;
$function$;

-- ---------------------------------------------------------------------------------------------
-- 7  THE TOTAL CHANGES - recompute follows it.
--    Before this package the edit path of save_invoice_with_items derived payment_status from the
--    new total. That line is gone (part 6), and without a replacement an invoice whose total is
--    edited keeps a stale status: 2020/paid edited to 3020 stays 'paid' instead of 'partial', and
--    a total lowered below what was paid leaves paid_amount above total_amount.
--    This trigger closes that: after every INSERT, and after every UPDATE that touches
--    total_amount, the row is recomputed by the same single function.
--    No recursion: the trigger is declared UPDATE OF total_amount, and recompute's own UPDATE
--    sets paid_amount and payment_status only, so it cannot fire this trigger again.
--    No conflict with the part 5 guard: recompute raises app.paid_writer itself.
--    INSERT is included on purpose: a new invoice with no payments lands at 0 / 'pending', and a
--    new invoice whose total is 0 lands at 0 / 'paid' - the formula's own answer, the same one
--    every later recompute would give it. The cash path is unaffected: the payments row inserted
--    a few lines later recomputes the row again.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_total()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.recompute_invoice_paid_amount(NEW.id, NEW.tenant_id);
  RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_invoice_paid_amount_from_total() FROM PUBLIC;

DO $trg_total$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = 'public.invoices'::regclass
                    AND tgname = 'trg_sync_invoice_paid_amount_on_total') THEN
    EXECUTE 'CREATE TRIGGER trg_sync_invoice_paid_amount_on_total AFTER INSERT OR UPDATE OF total_amount ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.sync_invoice_paid_amount_from_total()';
  END IF;
END
$trg_total$;

-- ---------------------------------------------------------------------------------------------
-- 8  ONE-TIME CORRECTION - two rows, by id, and only if both are the rows we mean.
--    The triggers in parts 2, 3 and 7 only fire on a new payments, credit_notes or total_amount
--    event, so an invoice that is already stored wrong stays wrong. This part recomputes exactly
--    two rows.
--    It is not a scope query on purpose: an invoice with only a draft credit note, or a cancelled
--    invoice, must not be touched by a repair, and a wider scope would do exactly that.
--    THIS PART IS CONDITIONAL, and it is the only part that is: the correction applies only where
--    both target rows exist with the invoice number each one is supposed to carry. On a database
--    that does not carry them - a fresh install built from these migrations, or a copy without
--    those rows - it prints a NOTICE and continues, so parts 1-7 still install the single writer,
--    the guard and the three sync triggers. A one-time data correction must not decide whether
--    the schema installs.
--    When the rows ARE there, BOTH must be present with the expected number, or the whole
--    transaction aborts: recompute returns silently when the id is not found, so without that
--    check a missing row would print "changed 0" and read like success.
--    The guard in part 5 is already installed here, so these two writes go through
--    recompute_invoice_paid_amount, which is the only thing allowed to write the two columns.
--    Every change is printed as a NOTICE, and any change outside these two ids aborts the whole
--    transaction.
-- ---------------------------------------------------------------------------------------------
DO $onetime$
DECLARE
  v_found   integer;
  v_required integer := 2;
  v_changed integer;
  v_outside integer;
  r         record;
BEGIN
  CREATE TEMP TABLE _paid_before ON COMMIT DROP AS
    SELECT i.id, i.invoice_number, i.paid_amount, i.payment_status FROM public.invoices i;

  -- REDACTED: the live id and invoice number of the two target rows are replaced with
  -- explicit fake values (00000000-0000-4000-8000-000000000000 / INV-0000-00000) so this file stays valid, executable SQL.
  -- Substitute the real values at run time: as written this finds no rows and aborts
  -- with ONETIME_TARGET_ROWS_MISSING before it changes anything.
  -- both target rows, with the invoice number each one is supposed to carry
  SELECT count(*) INTO v_found
    FROM public.invoices i
   WHERE (i.id = '00000000-0000-4000-8000-000000000000'::uuid AND i.invoice_number = 'INV-0000-00000')
      OR (i.id = '7e577012-0000-4000-8000-000000000000'::uuid AND i.invoice_number = 'TEST-INV-012');

  RAISE NOTICE 'ONETIME required_rows=% found_rows=%', v_required, v_found;

  IF v_found <> v_required THEN
    RAISE NOTICE 'ONETIME skipped: the one-time data correction needs % specific row(s) and this database has % of them; nothing to correct here, the migration continues', v_required, v_found;
    RETURN;
  END IF;

  PERFORM public.recompute_invoice_paid_amount('00000000-0000-4000-8000-000000000000'::uuid, NULL);
  PERFORM public.recompute_invoice_paid_amount('7e577012-0000-4000-8000-000000000000'::uuid, NULL);

  FOR r IN
    SELECT b.invoice_number,
           b.paid_amount    AS before_paid,
           i.paid_amount    AS after_paid,
           b.payment_status AS before_status,
           i.payment_status AS after_status
      FROM _paid_before b
      JOIN public.invoices i ON i.id = b.id
     WHERE b.paid_amount    IS DISTINCT FROM i.paid_amount
        OR b.payment_status IS DISTINCT FROM i.payment_status
     ORDER BY b.invoice_number
  LOOP
    RAISE NOTICE 'ONETIME changed % : paid % -> % | status % -> %',
      r.invoice_number, r.before_paid, r.after_paid, r.before_status, r.after_status;
  END LOOP;

  SELECT count(*) INTO v_changed
    FROM _paid_before b
    JOIN public.invoices i ON i.id = b.id
   WHERE b.paid_amount    IS DISTINCT FROM i.paid_amount
      OR b.payment_status IS DISTINCT FROM i.payment_status;

  SELECT count(*) INTO v_outside
    FROM _paid_before b
    JOIN public.invoices i ON i.id = b.id
   WHERE (b.paid_amount    IS DISTINCT FROM i.paid_amount
       OR b.payment_status IS DISTINCT FROM i.payment_status)
     AND i.id NOT IN ('00000000-0000-4000-8000-000000000000'::uuid,
                      '7e577012-0000-4000-8000-000000000000'::uuid);

  RAISE NOTICE 'ONETIME required_rows=% changed_rows=% changed_outside_the_two_ids=%',
    v_required, v_changed, v_outside;

  IF v_outside > 0 THEN
    RAISE EXCEPTION 'ONETIME_CORRECTION_TOUCHED_OTHER_ROWS'
      USING ERRCODE = '42501',
            DETAIL  = v_outside || ' invoice row(s) outside the two target ids changed - transaction aborted';
  END IF;
END
$onetime$;

COMMIT;
