-- 20261229172000_remaining_seven_from_live
--
-- آخر سبعة من الـ٣٢: posting_map_health · repair_metrics ·
-- block_client_expense_status_change · force_client_expense_pending ·
-- sync_payment_cash_movement · guard_payment_customer_matches_invoice ·
-- backfill_activity_logs_redaction.
--
-- منقولين من الكتالوج الحيّ بالحرف (pg_get_functiondef)، صفر تغيير في السلوك.
--
-- ملاحظة على backfill_activity_logs_redaction: ده مش دالة قراءة — ده ترحيل
-- بيانات مكتوب كدالة. بيعطّل تريجر activity_logs_no_update جوّه معاملته،
-- بيعدّل الصفوف اللي فيها مفاتيح حساسة، وبيرجّع عدد اللي اتغيّر. البوابة
-- عليه: مالك الجدول بس (session_user).

CREATE OR REPLACE FUNCTION public.posting_map_health(_tenant_id uuid)
 RETURNS TABLE(problem text, posting_key text, detail text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with expected(k, want) as (values
    ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
    ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
    ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('REVENUE','revenue'),
    ('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
    ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),
  have as (
    select m.posting_key, m.account_id, a.id as acct, a.is_active, a.account_type::text as atype, a.tenant_id as acct_tenant
    from public.posting_account_map m
    left join public.chart_of_accounts a on a.id = m.account_id
    where m.tenant_id = _tenant_id),
  dups as (
    select account_id, string_agg(posting_key,'+' order by posting_key) keys
    from have where acct is not null group by account_id
    having count(*) > 1 and string_agg(posting_key,'+' order by posting_key) <> 'GR_IR+GR_IR_CLEARING')
  select 'MISSING_KEY', e.k, null::text from expected e
   where not exists (select 1 from have h where h.posting_key = e.k)
  union all select 'BROKEN_REF', h.posting_key, h.account_id::text from have h where h.acct is null
  union all select 'INACTIVE_ACCOUNT', h.posting_key, h.acct::text from have h where h.acct is not null and h.is_active is false
  union all select 'WRONG_TENANT_ACCOUNT', h.posting_key, h.acct_tenant::text from have h
   where h.acct is not null and h.acct_tenant <> _tenant_id
  union all select 'INELIGIBLE_ACCOUNT', h.posting_key, h.atype from have h join expected e on e.k = h.posting_key
   where h.acct is not null and h.atype <> e.want
     and h.posting_key not in ('GR_IR','GR_IR_CLEARING','SALES_DISCOUNT','SALES_RETURNS')
  union all select 'DUPLICATE_ACCOUNT', d.keys, d.account_id::text from dups d;
$function$;

CREATE OR REPLACE FUNCTION public.repair_metrics()
 RETURNS TABLE(metric text, tenant_id uuid, value numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with cash as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code in ('1110','1120') group by 1),
  ar as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1130' group by 1),
  inv as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1140' group by 1),
  rev as (
    select a.tenant_id, sum(coalesce(e.credit_amount,0) - coalesce(e.debit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'revenue' group by 1),
  exp as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'expense' group by 1),
  csh as (select tenant_id, sum(case when transaction_type::text = 'income' then amount else -amount end) v
          from cash_transactions group by 1),
  tb as (select j.tenant_id, sum(e.debit_amount) d, sum(e.credit_amount) c
         from journal_entries e join journals j on j.id = e.journal_id group by 1)
  select 'gl_cash', c.tenant_id, round(c.v,2) from cash c
  union all select 'gl_receivable', a.tenant_id, round(a.v,2) from ar a
  union all select 'gl_inventory', i.tenant_id, round(i.v,2) from inv i
  union all select 'revenue', r.tenant_id, round(r.v,2) from rev r
  union all select 'expense', x.tenant_id, round(x.v,2) from exp x
  union all select 'net_profit', r.tenant_id, round(coalesce(r.v,0) - coalesce(x.v,0),2) from rev r full join exp x using (tenant_id)
  union all select 'cash_book_net', s.tenant_id, round(s.v,2) from csh s
  union all select 'trial_debit', t.tenant_id, round(t.d,2) from tb t
  union all select 'trial_credit', t.tenant_id, round(t.c,2) from tb t;
$function$;

CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  -- الدوال SECURITY DEFINER بتشتغل بـpostgres، فالشرط ده مش بيلمسها
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.sync_payment_cash_movement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- حركة للنقدي بس: أي طريقة دفع تانية مالهاش أثر على الخزنة حتى لو الحقل اتملى
    IF NEW.payment_method <> 'cash'::public.payment_method OR NEW.cash_register_id IS NULL THEN
      RETURN NULL;
    END IF;

    SELECT r.id, r.tenant_id, r.is_active INTO v_reg
    FROM public.cash_registers r WHERE r.id = NEW.cash_register_id FOR UPDATE;

    IF v_reg.id IS NULL THEN
      RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
    END IF;
    IF v_reg.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
    END IF;
    IF NOT v_reg.is_active THEN
      RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول' USING ERRCODE = 'check_violation';
    END IF;

    -- القيد الفريد هو الحارس النهائي: أي كتابة تانية لنفس الدفعة بتترمي، مهما كان مصدرها
    INSERT INTO public.cash_transactions (
      tenant_id, register_id, transaction_type, amount, balance_after,
      reference_type, reference_id, description, created_by
    ) VALUES (
      NEW.tenant_id, NEW.cash_register_id, 'income', NEW.amount, 0,
      'payment', NEW.id,
      'تحصيل: ' || COALESCE(NEW.payment_number, NEW.id::text), NEW.created_by
    )
    ON CONFLICT (reference_type, reference_id) WHERE reference_type = 'payment' DO NOTHING;

    RETURN NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.cash_transactions t
    WHERE t.reference_type = 'payment' AND t.reference_id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.backfill_activity_logs_redaction()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_n integer;
  v_guarded boolean;
begin
  if session_user <> (select pg_get_userbyid(c.relowner)
                      from pg_class c where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: the redaction backfill runs only as the table owner (session_user = %)', session_user
      using errcode = 'ZA002';
  end if;

  v_guarded := exists (select 1 from pg_trigger
                       where tgrelid = 'public.activity_logs'::regclass
                         and tgname = 'activity_logs_no_update' and not tgisinternal);
  if v_guarded then
    execute 'alter table public.activity_logs disable trigger activity_logs_no_update';
  end if;

  -- Same key list as the trigger, and the same function to decide whether a row would change.
  update public.activity_logs a
  set old_values = public.activity_logs_redact_row(a.old_values),
      new_values = public.activity_logs_redact_row(a.new_values)
  where (a.old_values ?| public.activity_logs_sensitive_keys()
         or a.new_values ?| public.activity_logs_sensitive_keys())
    and (public.activity_logs_redact_row(a.old_values) is distinct from a.old_values
         or public.activity_logs_redact_row(a.new_values) is distinct from a.new_values);
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.activity_logs enable trigger activity_logs_no_update';
  end if;

  return v_n;
end
$function$;
