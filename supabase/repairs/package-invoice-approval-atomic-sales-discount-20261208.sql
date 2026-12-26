-- package-invoice-approval-atomic-sales-discount-20261208.sql | sha256 of lines 2..N = b842c173a9783c7179607301c52775e87f9acc8db45a55588f50cdc06bb9b96a
--
-- ONE TRANSACTION. Not run on the published database. Not pushed, not merged.
--
-- WHAT THIS FILE DOES, IN THE ORDER IT DOES IT.
--
--   1  public.post_document_atomic
--        The body of package-post-document-atomic-guards-final-20261208.sql (1399c155), unchanged:
--        six guards, SOURCE_INVALID, AMOUNT_MISSING, AMOUNT_NEGATIVE, the explicit zero that is
--        still skipped, SIDE_INVALID (IS NULL OR NOT IN), EMPTY_JOURNAL on v_rows. Built from the
--        live text md5(prosrc) = 72170c5c472c4234bd5b148ec1b9094f, length 5100.
--
--   2  public.save_invoice_with_items
--        The body of package-D-invoice-born-draft-v4-20261208 (04885430), unchanged. It replaces
--        the live body md5 = 3b0d0a3081a769ddefa80838bdaa6eb9, length 11567: the invoice is born
--        draft/draft and the three approval columns are no longer written on insert. The same two
--        balance triggers follow it, zzz_lock_customer_invoices and zzz_sync_customer_balance_
--        invoices, with approval_status added to the UPDATE column list.
--
--   3  public.approve_invoice_posted
--        Based on package/20261206122000_approve_invoice_posted_service_role_and_pending.sql
--        (sha256 03155aae), with ONE change: the call to public.post_invoice_journal, a function
--        that does not exist on the published database, is replaced by a call to
--        public.post_document_atomic with the same payload save_invoice_with_items builds. Approval
--        and posting therefore happen in one transaction: the row is locked FOR UPDATE, the caller
--        is checked, approval_status becomes 'approved', the journal is posted, and the journal id
--        comes back. Any failure raises and takes the whole transaction with it, so the invoice
--        keeps the state it had and no journal is left behind.
--        Authority, all of it inside the function: the caller's company must equal
--        get_current_tenant(); the caller must hold the permission item 'invoices.approve', checked
--        with public.check_permission_item, the same helper the live triggers use for
--        'invoices.apply_discount' (admin always passes inside effective_permission_item, and the
--        item is granted per user or per role); and a call with no identity is refused with
--        SERVICE_ROLE_ONLY before anything else, because there is no approval without an actor.
--        Only approval_status =
--        'pending' is accepted; draft is refused, because the UI submits first (draft -> pending).
--        The approval permission is not seeded by this file. admin passes through
--        effective_permission_item's admin branch. Any other user needs an individual
--        invoices.approve grant. Which users get it by default is a decision that has not been
--        taken, so this file does not write permission rows for anyone.
--        EXECUTE is closed to anon: PUBLIC and anon are both revoked explicitly, because anon is a
--        member of PUBLIC by default and would otherwise inherit EXECUTE.
--        TODAY'S APPROVAL POSTS NO JOURNAL AT ALL. posting.ts sends hard-coded 1130/4000/2200, the
--        chart of accounts has no 2200, post_document_atomic raises "لم يتم العثور على الحساب: 2200",
--        and the edge function's try/catch swallows it: the invoice ends up approved with no journal.
--        So there is no working old journal to copy; this file produces the first working one. The
--        lines are resolved by posting_account_map keys (AR, REVENUE, VAT_PAYABLE, SALES_DISCOUNT),
--        the same keys save_invoice_with_items uses. The fourth line is a balance requirement, not a
--        policy change: the discount is subtracted from total and not from subtotal, so three lines
--        come out unbalanced (debit 1050 / credit 1150) and post_document_atomic refuses them.
--        The journal description carries the customer name after the invoice number, as the old edge
--        call did: 'فاتورة مبيعات رقم <invoice_number> - <customer name>', falling back to 'عميل'.
--        Each amount here is COALESCE(<column>, 0) with no cross-column fallback, so a missing amount
--        can never move the journal out of balance.
--        COALESCE(...,0) IS NOT COSMETIC: without it post_document_atomic raises AMOUNT_MISSING and
--        refuses the whole document, so an invoice whose tax_amount or discount_amount is NULL could
--        never be approved at all. Measured on a clean database: a raw call on an invoice with
--        1000/NULL/1000/NULL gives ERROR: AMOUNT_MISSING and journals = 0; with COALESCE(...,0) the
--        same invoice posts one journal, 1000.00/1000.00, in two lines, because the zero line is
--        skipped (IF v_amount = 0 THEN CONTINUE).
--        journal_date is not sent, so post_document_atomic uses CURRENT_DATE, the approval date, as
--        today. The approval date is the chosen rule for the approval path; the invoice date is not used there.
--        SECTION 2 AND SECTION 3 DIFFER ON ONE THING ON PURPOSE. save_invoice_with_items (section 2 =
--        the accepted D v4 body with COALESCE(...,0) on the four journal amounts and no other
--        difference) still sends journal_date = the invoice's creation date. approve_invoice_posted
--        (section 3) sends no journal_date, so the journal takes CURRENT_DATE, the approval date. In
--        practice only one of the two can post for a given invoice: the second call is refused.
--        Measured on this file: ALREADY_APPROVED when the invoice is already approved, and
--        ALREADY_POSTED when a journal exists while the invoice is still pending. Changing the
--        approval date to the invoice date is a separate accounting decision and is not in this file.
--        EXECUTE is granted to authenticated only; service_role is revoked and there is no
--        service-role path in the function at all.
--        AUTHORITY FOR APPROVAL LIVES IN THIS FUNCTION ALONE. The edge function keeps no role check
--        for approval: it calls the function and maps its error codes. The reject path is not part
--        of this change and keeps its own role check in the edge until rejection gets its own
--        authority in the database.
--        SECTION 5 COVERS OLD APPROVED INVOICES WITHOUT A JOURNAL ONLY. The rule "editing an
--        approved invoice returns it to pending" does not hold for any invoice that has a journal,
--        and every approval now creates one: reset_approval_on_invoice_item_change returns NULL
--        when private.has_posted_journal is true. This behaviour is not implemented for invoices
--        that already carry a journal. That is an open product/accounting decision, not taken here.
--        Until it is, an approved invoice is closed and void_invoice is the path.
--        NO_TENANT: a signed-in caller whose session has no default tenant is refused with
--        NO_TENANT before the isolation check, so "no tenant" never reads as "invoice not in
--        your company". The isolation message itself is unchanged (NOT_FOUND).
--        SELF-APPROVAL IS ALLOWED AND LOGGED, not refused: the live trigger
--        guard_invoice_self_approval (md5 7364e88f, the body of migration 20261206117000) writes the
--        activity_logs row with action = 'self_approval' when the approver is the creator, and this
--        function leaves that to the trigger instead of writing a second row.
--
--   4  public.require_invoice_journal + a deferred constraint trigger on public.invoices
--        A transaction that sets approval_status = 'approved' with no journal for that invoice
--        fails at COMMIT. This is the net for every other writer, including a raw UPDATE.
--
--   5  public.sync_invoice_status + the two reset functions and their triggers
--        From package-C-edit-approved-invoice-returns-pending (b353a9ef), unchanged.
--
--   6  posting_account_map: SALES_DISCOUNT -> account 4110 'خصم مسموح به' (Sales Discounts Allowed)
--        Until now the key SALES_DISCOUNT points at 4100, the same account as REVENUE, so the
--        discount is netted inside sales revenue. This section gives the discount its own account.
--        For every tenant that has a SALES_DISCOUNT row:
--          - the tenant's own 4110 row is used if it exists; otherwise any existing 4110 row is used
--            (chart_of_accounts.code is UNIQUE on its own, so there is at most one);
--          - a row found that way is used only when it is a revenue account with a debit normal
--            balance; anything else raises SALES_DISCOUNT_ACCOUNT_TAKEN and takes the whole file
--            back, instead of posting discounts to a foreign account;
--          - if no 4110 row exists anywhere, one is INSERTED (revenue, normal balance debit,
--            parent = the parent of that tenant's 4100, active). No existing account is updated or
--            deleted;
--          - the map row is repointed to 4110 only when it currently points at 4100. A map row
--            that points anywhere else raises SALES_DISCOUNT_MAP_UNEXPECTED.
--        A tenant with no SALES_DISCOUNT row is not touched. Journals already posted are not
--        touched: they keep the account they were posted to. Both journal builders (section 2 and
--        section 3) resolve SALES_DISCOUNT through this map, so both follow it.
--        The whole file is one transaction: if this section raises, none of sections 1-5 is kept.
--        Running the file twice is safe: the second run reports repointed=0, created=0.
--
-- THE JOURNAL BUILD IS DUPLICATED ON PURPOSE. The same jsonb_build_object payload appears in
-- save_invoice_with_items and in approve_invoice_posted. save_invoice_with_items is accepted as it
-- is and is not being changed to remove the repetition. Any change to the accounts, the sides, the
-- amounts, the journal_date or the memo wording has to be made in BOTH places.
--
-- WHY THE APPROVAL PATH NEEDS THIS: approve-invoice/index.ts writes approval_status = 'approved'
-- (line 230) and only then calls the posting RPC (line 249), and its catch (263-265) logs the
-- failure and lets the request return success. Nothing on the published database posts on approval:
-- 18 triggers over 17 functions, none of them calls post_document_atomic.
--
-- Measured on clean databases built in the same run from template0 plus the schema restore.
--
BEGIN;

-- ===== 1) post_document_atomic (final guards, unchanged) =====
CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_rows int := 0;
  v_cc uuid; v_pr uuid; v_dp uuid;
BEGIN
  PERFORM set_config('app.writer', 'post_document_atomic', true);
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  IF p_source_type IS NULL OR p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_INVALID: مصدر المستند ناقص (type=%, id=%)', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      IF v_line->>'amount' IS NULL THEN
        RAISE EXCEPTION 'AMOUNT_MISSING: سطر من غير مبلغ — لا يُرحَّل مستند بسطر ناقص'
          USING ERRCODE = 'check_violation';
      END IF;
      v_amount := round((v_line->>'amount')::numeric, 2);
      IF v_amount < 0 THEN
        RAISE EXCEPTION 'AMOUNT_NEGATIVE: سطر بمبلغ سالب (%) — لا يُرحَّل مستند بمبلغ سالب', v_amount
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_amount = 0 THEN CONTINUE; END IF;

      v_side := lower(v_line->>'side');
      IF v_side IS NULL OR v_side NOT IN ('debit','credit') THEN
        RAISE EXCEPTION 'SIDE_INVALID: سطر بجهة غير debit/credit (%) — لا يُرحَّل مستند بجهة غير معروفة', COALESCE(v_side,'NULL')
          USING ERRCODE = 'check_violation';
      END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );
      v_rows := v_rows + 1;

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF v_rows = 0 THEN
      RAISE EXCEPTION 'EMPTY_JOURNAL: قيد بلا سطور — لا يُرحَّل مستند بلا مبلغ'
        USING ERRCODE = 'check_violation';
    END IF;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
    RAISE;
  END;
END;
$function$;

-- ===== 2) save_invoice_with_items (D v4 body, unchanged) + the two balance triggers =====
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
  v_pay_status   payment_status := 'pending'::payment_status;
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
      v_pay_status := 'paid'::payment_status;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, paid_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'draft'::document_status),
      v_pay_status,
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      v_paid,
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
      payment_status  = CASE
                          WHEN COALESCE(paid_amount, 0) <= 0 THEN 'pending'::payment_status
                          WHEN COALESCE(paid_amount, 0) >= COALESCE((p_header->>'total_amount')::numeric, total_amount)
                            THEN 'paid'::payment_status
                          ELSE 'partial'::payment_status
                        END,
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

-- the two balance triggers: live text, one word added to each column list
DROP TRIGGER IF EXISTS zzz_lock_customer_invoices ON public.invoices;
CREATE TRIGGER zzz_lock_customer_invoices BEFORE INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status, approval_status ON public.invoices FOR EACH ROW EXECUTE FUNCTION lock_customer_for_doc();

DROP TRIGGER IF EXISTS zzz_sync_customer_balance_invoices ON public.invoices;
CREATE TRIGGER zzz_sync_customer_balance_invoices AFTER INSERT OR DELETE OR UPDATE OF customer_id, total_amount, status, approval_status ON public.invoices FOR EACH ROW EXECUTE FUNCTION sync_customer_balance_from_doc();

-- ===== 3) approve_invoice_posted (based on 03155aae, posting call + permission + journal guard) =====
-- النسخة اللي في الريبو بترجّع jsonb؛ النسخة دي بترجّع uuid (معرّف القيد)، فتغيير نوع الإرجاع
-- بيحتاج DROP قبل CREATE. لو الدالة مش موجودة على القاعدة (زي المنشورة: الكتالوج فيها صفر
-- approve_invoice_posted) السطر ده no-op.
DROP FUNCTION IF EXISTS public.approve_invoice_posted(uuid);

CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  PERFORM set_config('app.writer', 'approve_invoice_posted', true);

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  -- مفيش اعتماد بلا فاعل: أي نداء بلا هوية مستخدم مرفوض، ومفيش فرع service_role بيعدّي.
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_invoice_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  -- فرق صريح بين «الجلسة بلا مستأجر افتراضي» و«الفاتورة مش في مستأجرك»: من غير الحارس ده
  -- الحالتين بيطلعوا NOT_FOUND، والمستخدم بيدوّر على فاتورة موجودة.
  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_permission_item('invoices.approve') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
      USING ERRCODE = '42501';
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.approval_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح pending فقط', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('invoice', _invoice_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للفاتورة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = auth.uid(),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  v_journal := public.post_document_atomic(
    'invoice.approved',
    'invoice',
    _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
      -- posting.ts مبيبعتش journal_date أصلًا، فـpost_document_atomic بياخد CURRENT_DATE.
      'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv.invoice_number, _invoice_id::text)
                     || ' - ' || COALESCE((SELECT c.name FROM public.customers c
                                              JOIN public.invoices i ON i.customer_id = c.id
                                             WHERE i.id = _invoice_id), 'عميل'),
      -- الحسابات بتتحل من posting_account_map بمفاتيح، زي save_invoice_with_items:
      -- AR → 1130 · REVENUE → 4100 · VAT_PAYABLE → 2120 · SALES_DISCOUNT → 4110 (القسم 6 من الملف ده بينقل المفتاح من 4100 إلى 4110).
      -- السطر الرابع شرط توازن مش تغيير سياسة: الخصم بيتخصم من total ومش من subtotal، فمن غيره
      -- القيد بيطلع غير متوازن (مدين 1050 / دائن 1150) وpost_document_atomic بترفضه.
      'lines', (
        SELECT jsonb_build_array(
                 jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),           'memo', 'ذمم العملاء — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal, 0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),             'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0),        'memo', 'خصم مسموح به — ' || i.invoice_number)
               )
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;

-- الصلاحيات صريحة: الـedge function بتناديها بجلسة المستخدم، فـauthenticated لازم تنفّذها.
-- المنع جوه الدالة (مستأجر + صلاحية invoices.approve + pending فقط)، مش من الصلاحية نفسها.
REVOKE ALL ON FUNCTION public.approve_invoice_posted(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.approve_invoice_posted(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.approve_invoice_posted(uuid) TO authenticated;

-- ===== 4) require_invoice_journal + deferred constraint trigger =====
CREATE OR REPLACE FUNCTION public.require_invoice_journal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_old_status text;
BEGIN
  IF NEW.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NULL;
  END IF;
  IF NEW.status = 'cancelled' THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    v_old_status := OLD.approval_status;
    IF v_old_status IS NOT DISTINCT FROM 'approved' THEN
      RETURN NULL;
    END IF;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journals j
     WHERE j.source_type = 'invoice' AND j.source_id = NEW.id
  ) THEN
    RAISE EXCEPTION 'APPROVED_WITHOUT_JOURNAL: الفاتورة % معتمدة بدون قيد محاسبي', NEW.invoice_number
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END;
$function$;

drop trigger if exists trg_require_invoice_journal on public.invoices;
create constraint trigger trg_require_invoice_journal
  after insert or update of approval_status on public.invoices
  deferrable initially deferred
  for each row
  execute function public.require_invoice_journal();

-- ===== 5) sync_invoice_status + the two reset functions (package-C, unchanged) =====
-- This section covers old approved invoices without a journal only.
-- The rule "editing an approved invoice returns it to pending" is not implemented for invoices that
-- already carry a journal, because reset_approval_on_invoice_item_change returns NULL as soon as
-- private.has_posted_journal('invoice', _pid) is true, and every approval now creates a journal.
-- That is an open product/accounting decision, not taken here. Until it is decided, an approved
-- invoice is closed and void_invoice is the path.
-- 1) the live body, verbatim
CREATE OR REPLACE FUNCTION public.sync_invoice_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if tg_op = 'INSERT' then
    if new.approval_status = 'approved'
       and coalesce(new.status, 'pending'::public.document_status)
           not in ('cancelled'::public.document_status, 'completed'::public.document_status) then
      new.status := 'approved'::public.document_status;
    end if;
    return new;
  end if;

  if new.approval_status is not distinct from old.approval_status then
    return new;
  end if;
  -- never overwrite a document that is already closed
  if new.status in ('cancelled'::public.document_status, 'completed'::public.document_status) then
    return new;
  end if;
  if new.approval_status = 'approved' then
    new.status := 'approved'::public.document_status;
  elsif old.approval_status = 'approved' then
    new.status := 'pending'::public.document_status;
  end if;
  return new;
end;
$function$;

-- 2) the live trigger, recreated without the column list (see the header)
DROP TRIGGER IF EXISTS trg_sync_invoice_status ON public.invoices;
CREATE TRIGGER trg_sync_invoice_status
  BEFORE INSERT OR UPDATE ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION public.sync_invoice_status();

-- 3) header-field reset
CREATE OR REPLACE FUNCTION public.reset_approval_on_invoice_edit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF OLD.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;
  IF OLD.status IN ('cancelled','completed') OR NEW.status IN ('cancelled','completed') THEN
    RETURN NEW;
  END IF;
  IF private.has_posted_journal('invoice', OLD.id) THEN
    RETURN NEW;
  END IF;
  IF NEW.approval_status IS DISTINCT FROM OLD.approval_status THEN
    RETURN NEW;
  END IF;
  IF NEW.subtotal        IS NOT DISTINCT FROM OLD.subtotal
     AND NEW.total_amount    IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.tax_amount      IS NOT DISTINCT FROM OLD.tax_amount
     AND NEW.discount_amount IS NOT DISTINCT FROM OLD.discount_amount
     AND NEW.customer_id     IS NOT DISTINCT FROM OLD.customer_id
     AND NEW.due_date        IS NOT DISTINCT FROM OLD.due_date
     AND NEW.invoice_number  IS NOT DISTINCT FROM OLD.invoice_number THEN
    RETURN NEW;
  END IF;
  NEW.approval_status := 'pending';
  NEW.approved_at := NULL;
  NEW.approved_by := NULL;
  RETURN NEW;
END $function$;

revoke all on function public.reset_approval_on_invoice_edit() from public, anon, authenticated;

DROP TRIGGER IF EXISTS trg_reset_approval_on_edit ON public.invoices;
CREATE TRIGGER trg_reset_approval_on_edit
  BEFORE UPDATE ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION public.reset_approval_on_invoice_edit();

-- 4) line changes
CREATE OR REPLACE FUNCTION public.reset_approval_on_invoice_item_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _pid      uuid := COALESCE(NEW.invoice_id, OLD.invoice_id);
  _status   public.document_status;
  _approval text;
BEGIN
  SELECT i.status, i.approval_status INTO _status, _approval
    FROM public.invoices i WHERE i.id = _pid;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;
  IF _approval IS DISTINCT FROM 'approved' THEN
    RETURN NULL;
  END IF;
  IF _status IN ('cancelled','completed') THEN
    RETURN NULL;
  END IF;
  IF private.has_posted_journal('invoice', _pid) THEN
    RETURN NULL;
  END IF;
  UPDATE public.invoices
     SET approval_status = 'pending',
         approved_at = NULL,
         approved_by = NULL
   WHERE id = _pid;
  RETURN NULL;
END $function$;

revoke all on function public.reset_approval_on_invoice_item_change() from public, anon, authenticated;

DROP TRIGGER IF EXISTS trg_reset_approval_on_item_change ON public.invoice_items;
CREATE TRIGGER trg_reset_approval_on_item_change
  AFTER INSERT OR UPDATE OR DELETE ON public.invoice_items
  FOR EACH ROW EXECUTE FUNCTION public.reset_approval_on_invoice_item_change();

-- ===== 6) posting_account_map: SALES_DISCOUNT -> 4110 =====
DO $do$
DECLARE
  r record; v_4100 record; v_4110 uuid; v_ok boolean;
  v_changed int := 0; v_created int := 0; v_kept int := 0;
BEGIN
  FOR r IN
    SELECT m.id AS map_id, m.tenant_id, m.account_id, c.code AS cur_code
      FROM public.posting_account_map m
      JOIN public.chart_of_accounts c ON c.id = m.account_id
     WHERE m.posting_key = 'SALES_DISCOUNT'
  LOOP
    IF r.cur_code = '4110' THEN
      v_kept := v_kept + 1;
      CONTINUE;
    END IF;
    IF r.cur_code IS DISTINCT FROM '4100' THEN
      RAISE EXCEPTION 'SALES_DISCOUNT_MAP_UNEXPECTED: tenant % maps SALES_DISCOUNT to account %', r.tenant_id, r.cur_code
        USING ERRCODE = 'check_violation';
    END IF;

    -- the tenant's own 4110 first, then any 4110 (code is unique across the chart)
    SELECT id INTO v_4110 FROM public.chart_of_accounts
     WHERE code = '4110' AND tenant_id IS NOT DISTINCT FROM r.tenant_id LIMIT 1;
    IF v_4110 IS NULL THEN
      SELECT id INTO v_4110 FROM public.chart_of_accounts WHERE code = '4110' LIMIT 1;
    END IF;

    IF v_4110 IS NOT NULL THEN
      SELECT (account_type = 'revenue' AND normal_balance = 'debit') INTO v_ok
        FROM public.chart_of_accounts WHERE id = v_4110;
      IF v_ok IS NOT TRUE THEN
        RAISE EXCEPTION 'SALES_DISCOUNT_ACCOUNT_TAKEN: account 4110 already exists and it is not a revenue account with a debit normal balance'
          USING ERRCODE = 'check_violation';
      END IF;
    ELSE
      SELECT * INTO v_4100 FROM public.chart_of_accounts WHERE id = r.account_id;
      INSERT INTO public.chart_of_accounts(tenant_id, code, name, name_en, account_type, normal_balance, parent_id, is_active, description)
      VALUES (r.tenant_id, '4110', 'خصم مسموح به', 'Sales Discounts Allowed', 'revenue', 'debit', v_4100.parent_id, true,
              'حساب مقابل للإيراد: الخصم التجاري المسموح به للعملاء')
      RETURNING id INTO v_4110;
      v_created := v_created + 1;
    END IF;

    UPDATE public.posting_account_map SET account_id = v_4110, updated_at = now() WHERE id = r.map_id;
    v_changed := v_changed + 1;
  END LOOP;
  RAISE NOTICE 'SALES_DISCOUNT: repointed=%, created 4110=%, already on 4110=%', v_changed, v_created, v_kept;
END
$do$;

COMMIT;
