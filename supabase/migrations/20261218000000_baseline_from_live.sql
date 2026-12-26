-- 20261218000000_baseline_from_live.sql
-- ===========================================================================
-- INVALID UNTIL REGENERATED: generated from the catalog snapshot with digest f637e0d720429243.
-- Regenerate with baseline/regenerate.sh against a current snapshot before using it as
-- a baseline; live functions and main's migrations both move.
--
-- Generated, not written by hand: baseline/generate.py reads the snapshot in
-- baseline/live/ (read-only catalog queries) and the same dump taken on a baseline-free
-- build in baseline/local_base/, and emits the difference as idempotent SQL.
--
-- Owns: relations, constraints, indexes, functions, triggers and grants that exist on live
-- and not in the migrations.
-- Does NOT own: the paid_amount cluster (main migration 20261209142300), the tenant_id
-- NOT NULL/DEFAULT differences (the migrations are stricter than live on purpose), and
-- anon's grants on the *_safe views and on sequences (live defects; main already revoked
-- them, so the baseline follows main and live is the side that needs the revoke).
-- ===========================================================================
begin;

-- ---- sequences -----------------------------------------------------------
create sequence if not exists public.cash_txn_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.cash_txn_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.cash_txn_seq to authenticated;
grant select, usage on sequence public.cash_txn_seq to service_role;
create sequence if not exists public.credit_note_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.credit_note_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.credit_note_seq to authenticated;
grant select, usage on sequence public.credit_note_seq to service_role;
create sequence if not exists public.delivery_note_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.delivery_note_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.delivery_note_seq to authenticated;
grant select, usage on sequence public.delivery_note_seq to service_role;
create sequence if not exists public.expense_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.expense_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.expense_seq to authenticated;
grant select, usage on sequence public.expense_seq to service_role;
create sequence if not exists public.goods_receipt_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.goods_receipt_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.goods_receipt_seq to authenticated;
grant select, usage on sequence public.goods_receipt_seq to service_role;
create sequence if not exists public.journal_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.journal_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.journal_seq to authenticated;
grant select, usage on sequence public.journal_seq to service_role;
create sequence if not exists public.migration_log_id_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.migration_log_id_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.migration_log_id_seq to service_role;
create sequence if not exists public.payment_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.payment_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.payment_seq to authenticated;
grant select, usage on sequence public.payment_seq to service_role;
create sequence if not exists public.purchase_invoice_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.purchase_invoice_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.purchase_invoice_seq to authenticated;
grant select, usage on sequence public.purchase_invoice_seq to service_role;

-- ---- tables that exist only on live --------------------------------------
create table if not exists public._backfill_20261205_sales_role (
  user_role_id uuid not null,
  tenant_id uuid,
  applied_at timestamp with time zone default now() not null
);
revoke all on table public._backfill_20261205_sales_role from public, anon, authenticated, service_role;
create table if not exists public.migration_log (
  id bigint default nextval('migration_log_id_seq'::regclass) not null,
  filename text not null,
  file_sha256 text not null,
  file_lines integer not null,
  environment text not null,
  applied_at timestamp with time zone default now() not null,
  applied_by text default SESSION_USER not null,
  touched_objects text[] default '{}'::text[] not null,
  note text
);
revoke all on table public.migration_log from public, anon, authenticated, service_role;

-- ---- constraints that exist only on live ---------------------------------
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = '_backfill_20261205_sales_role_pkey' and conrelid = 'public._backfill_20261205_sales_role'::regclass) then
    alter table public._backfill_20261205_sales_role add constraint _backfill_20261205_sales_role_pkey PRIMARY KEY (user_role_id);
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'invoices_approval_source_check' and conrelid = 'public.invoices'::regclass) then
    alter table public.invoices add constraint invoices_approval_source_check CHECK (((approval_source IS NULL) OR (approval_source = ANY (ARRAY['auto'::text, 'manual'::text]))));
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'invoices_warehouse_id_fkey' and conrelid = 'public.invoices'::regclass) then
    alter table public.invoices add constraint invoices_warehouse_id_fkey FOREIGN KEY (warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT;
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'migration_log_environment_chk' and conrelid = 'public.migration_log'::regclass) then
    alter table public.migration_log add constraint migration_log_environment_chk CHECK ((environment = ANY (ARRAY['published'::text, 'copy'::text])));
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'migration_log_filename_sha_key' and conrelid = 'public.migration_log'::regclass) then
    alter table public.migration_log add constraint migration_log_filename_sha_key UNIQUE (filename, file_sha256);
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'migration_log_pkey' and conrelid = 'public.migration_log'::regclass) then
    alter table public.migration_log add constraint migration_log_pkey PRIMARY KEY (id);
  end if;
end $do$;
do $do$ begin
  if not exists (select 1 from pg_constraint where conname = 'payments_amount_positive' and conrelid = 'public.payments'::regclass) then
    alter table public.payments add constraint payments_amount_positive CHECK ((amount > (0)::numeric));
  end if;
end $do$;

-- ---- indexes -------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS _backfill_20261205_sales_role_pkey ON public._backfill_20261205_sales_role USING btree (user_role_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_cash_tx_payment_ref ON public.cash_transactions USING btree (reference_type, reference_id) WHERE (reference_type = 'payment'::text);
CREATE INDEX IF NOT EXISTS idx_invoices_warehouse ON public.invoices USING btree (warehouse_id);
CREATE UNIQUE INDEX IF NOT EXISTS migration_log_filename_sha_key ON public.migration_log USING btree (filename, file_sha256);
CREATE UNIQUE INDEX IF NOT EXISTS migration_log_pkey ON public.migration_log USING btree (id);
drop index if exists public.idx_dpl_failed;

-- ---- function definitions from live --------------------------------------
-- public._assert_cash_register(p_tenant uuid, p_register uuid)
CREATE OR REPLACE FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  SELECT r.id, r.tenant_id, r.is_active INTO v_reg
    FROM public.cash_registers r WHERE r.id = p_register;

  IF v_reg.id IS NULL THEN
    RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
  END IF;
  IF v_reg.tenant_id IS DISTINCT FROM p_tenant THEN
    RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
  END IF;
  IF NOT v_reg.is_active THEN
    RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول — افتحه أو اختار صندوق تاني'
      USING ERRCODE = 'check_violation';
  END IF;
END;
$function$;
revoke all on function public._assert_cash_register(p_tenant uuid, p_register uuid) from public, anon, authenticated, service_role;

-- public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid)
CREATE OR REPLACE FUNCTION public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
      AND COALESCE(is_posted, false) = true
  );
$function$;
revoke all on function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) from public, anon, authenticated, service_role;

-- public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
CREATE OR REPLACE FUNCTION public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_payment_id uuid;
  v_payment_number text;
  v_journal uuid;
  v_debit_key text;
  v_invoice_number text;
  v_total numeric(15,2);
  v_paid numeric(15,2);
  v_new_paid numeric(15,2);
  v_new_status public.payment_status;
BEGIN
  v_debit_key := CASE WHEN p_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  INSERT INTO public.payments (
    invoice_id, customer_id, amount, payment_method, payment_date,
    reference_number, notes, cash_register_id, tenant_id, created_by
  ) VALUES (
    p_invoice_id,
    (SELECT i.customer_id FROM public.invoices i WHERE i.id = p_invoice_id),
    p_amount,
    p_method::payment_method,
    p_payment_date,
    p_reference,
    p_notes,
    p_register,
    p_tenant,
    auth.uid()
  ) RETURNING id, payment_number INTO v_payment_id, v_payment_number;

  -- تحديث الفاتورة في نفس المعاملة (كان شغل الـEdge قبل v7، وشاله v7 بالغلط)
  SELECT i.invoice_number, COALESCE(i.total_amount,0), COALESCE(i.paid_amount,0)
    INTO v_invoice_number, v_total, v_paid
    FROM public.invoices i WHERE i.id = p_invoice_id;

  v_new_paid := v_paid + p_amount;
  v_new_status := CASE
    WHEN v_new_paid >= v_total THEN 'paid'::public.payment_status
    WHEN v_new_paid > 0        THEN 'partial'::public.payment_status
    ELSE 'pending'::public.payment_status
  END;

  UPDATE public.invoices i
     SET paid_amount = v_new_paid,
         payment_status = v_new_status
   WHERE i.id = p_invoice_id;

  v_journal := public.post_document_atomic(
    CASE WHEN p_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    v_payment_id,
    jsonb_build_object(
      'tenant_id', p_tenant,
      'journal_date', p_payment_date,
      'description', 'سداد على فاتورة ' || COALESCE(v_invoice_number, p_invoice_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', p_amount, 'memo', 'تحصيل — ' || COALESCE(v_invoice_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', p_amount, 'memo', 'ذمم العملاء — ' || COALESCE(v_invoice_number,''))
      )
    )
  );

  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'payment_number', v_payment_number,
    'invoice_id', p_invoice_id,
    'amount', p_amount,
    'journal_id', v_journal
  );
END;
$function$;
revoke all on function public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) from public, anon, authenticated, service_role;

-- public.activity_logs_append_only()
CREATE OR REPLACE FUNCTION public.activity_logs_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
            from pg_proc p
            join pg_class c on c.oid = 'public.activity_logs'::regclass
           where p.oid = any (array[to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                    to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
             and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;
revoke all on function public.activity_logs_append_only() from public, anon, authenticated, service_role;

-- public.activity_logs_identifying_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
revoke all on function public.activity_logs_identifying_keys() from public, anon, authenticated, service_role;

-- public.activity_logs_redact()
CREATE OR REPLACE FUNCTION public.activity_logs_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;
revoke all on function public.activity_logs_redact() from public, anon, authenticated, service_role;

-- public.activity_logs_redact_row(p_row jsonb)
CREATE OR REPLACE FUNCTION public.activity_logs_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.activity_logs_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.activity_logs_identifying_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  foreach v_key in array public.activity_logs_secret_keys() loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
revoke all on function public.activity_logs_redact_row(p_row jsonb) from public, anon, authenticated, service_role;

-- public.activity_logs_retention_allowed()
CREATE OR REPLACE FUNCTION public.activity_logs_retention_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_get_userbyid(c.relowner) into v_owner
    from pg_class c where c.oid = 'public.activity_logs'::regclass;
  -- The owner path is decided before the shared role is looked at, on purpose: if the role is
  -- missing, the owner must still be able to run retention, and the answer must not depend on the
  -- order of the conditions below.
  if session_user = v_owner then
    return true;
  end if;
  -- A missing role is a refusal, not an error: pg_has_role() would raise 42704 and turn a
  -- "you may not purge" into a crash. to_regrole() answers NULL instead.
  v_role := to_regrole('nazra_retention');
  if v_role is null then
    return false;
  end if;
  return pg_has_role(session_user, v_role, 'MEMBER');
end;
$function$;
revoke all on function public.activity_logs_retention_allowed() from public, anon, authenticated, service_role;

-- public.activity_logs_secret_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_secret_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;
revoke all on function public.activity_logs_secret_keys() from public, anon, authenticated, service_role;

-- public.activity_logs_sensitive_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;
revoke all on function public.activity_logs_sensitive_keys() from public, anon, authenticated, service_role;

-- public.approve_expense_posted(p_expense_id uuid)
CREATE OR REPLACE FUNCTION public.approve_expense_posted(p_expense_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_exp record;
  v_journal uuid;
  v_credit_key text;
BEGIN
  PERFORM set_config('app.writer', 'approve_expense_posted', true);

  SELECT e.id, e.tenant_id, e.expense_number, e.amount, e.status, e.payment_method, e.created_by
    INTO v_exp
    FROM public.expenses e WHERE e.id = p_expense_id
    FOR UPDATE;

  IF v_exp.id IS NULL THEN
    RAISE EXCEPTION 'EXPENSE_NOT_FOUND: المصروف غير موجود' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_expense_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: المصروف غير موجود في مستأجرك';
  END IF;
  -- نفس شرط الـEdge: admin أو accountant أو مفتاح expenses.approve (توسيع مش استبدال)
  IF NOT (
       public.has_role(auth.uid(), 'admin'::public.app_role)
    OR public.has_role(auth.uid(), 'accountant'::public.app_role)
    OR public.check_permission_item('expenses.approve')
  ) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف يحتاج صلاحية «اعتماد المصروفات»'
      USING ERRCODE = '42501';
  END IF;

  -- مفيش اعتماد ذاتي: اللي أنشأ المصروف مايعتمدوش
  IF v_exp.created_by IS NOT NULL AND v_exp.created_by = auth.uid() THEN
    RAISE EXCEPTION 'SELF_APPROVAL: مينفعش تعتمد مصروف أنت اللي أنشأته — اعتماده لازم يكون من حد تاني'
      USING ERRCODE = '42501';
  END IF;

  IF v_exp.status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: المصروف معتمد بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_exp.status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد مصروف في حالة % — المسموح pending فقط', coalesce(v_exp.status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('expense', p_expense_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للمصروف قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.expenses
     SET status = 'approved',
         approved_by = auth.uid()
   WHERE id = p_expense_id;

  v_credit_key := CASE WHEN v_exp.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    'expense.approved',
    'expense',
    p_expense_id,
    jsonb_build_object(
      'tenant_id', v_exp.tenant_id,
      'description', 'مصروف رقم ' || COALESCE(v_exp.expense_number, p_expense_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', 'EXPENSE_DEFAULT', 'side', 'debit',  'amount', COALESCE(v_exp.amount,0), 'memo', 'مصروف — ' || COALESCE(v_exp.expense_number,'')),
        jsonb_build_object('account_code', v_credit_key,     'side', 'credit', 'amount', COALESCE(v_exp.amount,0), 'memo', 'دفع مصروف — ' || COALESCE(v_exp.expense_number,''))
      )
    )
  );

  RETURN v_journal;
END;
$function$;
revoke all on function public.approve_expense_posted(p_expense_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.approve_expense_posted(p_expense_id uuid) to authenticated;

-- public.audit_masked_keys()
CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
revoke all on function public.audit_masked_keys() from public, anon, authenticated, service_role;

-- public.audit_redact_row(p_row jsonb)
CREATE OR REPLACE FUNCTION public.audit_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.audit_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.audit_masked_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  -- everything the map redacts that is not one of the five masked keys: credentials, dropped whole
  foreach v_key in array array(select k
                                 from unnest(public.audit_sensitive_keys()) as k
                                where k <> all (public.audit_masked_keys())) loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
revoke all on function public.audit_redact_row(p_row jsonb) from public, anon, authenticated, service_role;

-- public.audit_sensitive_keys()
CREATE OR REPLACE FUNCTION public.audit_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- every key this package redacts: the five masked keys plus the credentials dropped to null
  select public.audit_masked_keys() || array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret','two_factor_secret',
    'password','password_hash','encrypted_password','password_salt','salt',
    'api_key','anon_key','service_role_key','jwt_secret','hmac_key',
    'access_token','refresh_token','session_token','confirmation_token','token_hash',
    'link_token_hash','refresh_token_hmac_key','client_secret','client_secret_hash',
    'private_key']::text[];
$function$;
revoke all on function public.audit_sensitive_keys() from public, anon, authenticated, service_role;

-- public.audit_trail_append_only()
CREATE OR REPLACE FUNCTION public.audit_trail_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
begin
  -- This function is NOT SECURITY DEFINER, so current_user here is the role that is really
  -- running the statement. current_user alone is NOT enough, and that was a measured hole: the
  -- dedicated path is a SECURITY DEFINER caller, so by the time its DELETE reaches this trigger the
  -- effective user is the owner, and SET ROLE moves current_user too. The identity test therefore
  -- has to be on session_user, which SET ROLE cannot change and which stays the role that actually
  -- connected, even through a SECURITY DEFINER call.
  --
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Two things must both hold, and each is checked rather
  -- than assumed: session_user is the table owner or a member of the dedicated retention role
  -- (nazra_retention: no login, no privileges on this table, EXECUTE on that one function), and the
  -- retention function is owned by the same owner as the table (so the definer call cannot be
  -- repointed at another owner's function). A client can set the flag, but its session_user is
  -- neither, so the gate stays shut. TRUNCATE never takes this branch.
  --
  -- SCOPE OF THIS GUARANTEE, stated plainly: the guard stops NON-OWNER roles. It does not stop the
  -- owner role, and it cannot: the owner can drop the trigger. That is why the retention runs under
  -- a role that is not the owner, and why the ownership question is recorded as a follow-up.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and (session_user = (select pg_get_userbyid(c.relowner)
                            from pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal apart from a plain
  -- privilege refusal, which is what PostgreSQL raises with 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;
revoke all on function public.audit_trail_append_only() from public, anon, authenticated, service_role;

-- public.audit_trail_redact()
CREATE OR REPLACE FUNCTION public.audit_trail_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value  := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;
revoke all on function public.audit_trail_redact() from public, anon, authenticated, service_role;

-- public.backfill_activity_logs_redaction()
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
revoke all on function public.backfill_activity_logs_redaction() from public, anon, authenticated, service_role;

-- public.block_client_expense_status_change()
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
revoke all on function public.block_client_expense_status_change() from public, anon, authenticated, service_role;

-- public.create_payment_posted(p_payload jsonb)
CREATE OR REPLACE FUNCTION public.create_payment_posted(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_invoice record;
  v_amount numeric(15,2);
  v_method text;
  v_payment_date date;
  v_due numeric(15,2);
  v_payload_customer uuid;
BEGIN
  PERFORM set_config('app.writer', 'create_payment_posted', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: create_payment_posted تحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  -- نفس سياسة الـEdge بالحرف: صلاحية قسم المدفوعات (create)
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  IF NULLIF(p_payload->>'invoice_id','') IS NULL THEN
    RAISE EXCEPTION 'INVOICE_REQUIRED: كل دفعة لازم تكون على فاتورة — invoice_id إلزامي'
      USING ERRCODE = 'check_violation';
  END IF;

  v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_payload_customer := NULLIF(p_payload->>'customer_id','')::uuid;

  SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
         COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
    INTO v_invoice
    FROM public.invoices i
   WHERE i.id = (p_payload->>'invoice_id')::uuid
   FOR UPDATE;

  IF v_invoice.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;
  IF v_invoice.tenant_id IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.is_approved_invoice(v_invoice.status, v_invoice.approval_status) THEN
    RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة مش معتمدة (الحالة % / %) — اعتمدها الأول',
      COALESCE(v_invoice.status::text,'<NULL>'), COALESCE(v_invoice.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_payload_customer IS NOT NULL AND v_payload_customer IS DISTINCT FROM v_invoice.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_MISMATCH: عميل الدفعة مختلف عن عميل الفاتورة'
      USING ERRCODE = 'check_violation';
  END IF;

  -- المتبقي بتعبير النظام: total_amount - paid_amount (بيشمل إشعارات الدائن والدفعات)
  v_due := v_invoice.total_amount - v_invoice.paid_amount;
  IF v_due <= 0 THEN
    RAISE EXCEPTION 'INVOICE_PAID: الفاتورة مسددة بالكامل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_amount > v_due + 0.01 THEN
    RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: المبلغ أكبر من المتبقي على الفاتورة (المتبقي %)', v_due
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF NULLIF(p_payload->>'cash_register_id','') IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: الدفعة النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, (p_payload->>'cash_register_id')::uuid);
  END IF;

  RETURN public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method, v_payment_date,
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid
  );
END;
$function$;
revoke all on function public.create_payment_posted(p_payload jsonb) from public, anon, authenticated, service_role;
grant execute on function public.create_payment_posted(p_payload jsonb) to authenticated;

-- public.force_client_expense_pending()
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
revoke all on function public.force_client_expense_pending() from public, anon, authenticated, service_role;

-- public.guard_payment_customer_matches_invoice()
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
revoke all on function public.guard_payment_customer_matches_invoice() from public, anon, authenticated, service_role;
grant execute on function public.guard_payment_customer_matches_invoice() to service_role;

-- public.migration_log_append_only()
CREATE OR REPLACE FUNCTION public.migration_log_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  raise exception 'migration_log append-only: % مرفوض', tg_op;
end;
$function$;
revoke all on function public.migration_log_append_only() from public, anon, authenticated, service_role;
grant execute on function public.migration_log_append_only() to authenticated;
grant execute on function public.migration_log_append_only() to service_role;

-- public.migration_log_stamp()
CREATE OR REPLACE FUNCTION public.migration_log_stamp()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();
  return new;
end;
$function$;
revoke all on function public.migration_log_stamp() from public, anon, authenticated, service_role;
grant execute on function public.migration_log_stamp() to authenticated;
grant execute on function public.migration_log_stamp() to service_role;

-- public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- The flag is transaction-local, but a raise inside the loop would leave it 'on' for the rest of
  -- the transaction, and anything else running there could then delete log rows. So it is cleared on
  -- the way out of a failure too, before the error is passed on.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id = p_tenant
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
revoke all on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;

-- public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- Same guard on the flag as purge_old_activity_logs: cleared on the failure path too.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id is null
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
revoke all on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to nazra_retention;

-- public.record_payment_posted(p_payment_id uuid)
CREATE OR REPLACE FUNCTION public.record_payment_posted(p_payment_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_pay record;
  v_journal uuid;
  v_debit_key text;
BEGIN
  PERFORM set_config('app.writer', 'record_payment_posted', true);

  SELECT p.id, p.tenant_id, p.payment_number, p.amount, p.payment_method, p.invoice_id
    INTO v_pay
    FROM public.payments p WHERE p.id = p_payment_id
    FOR UPDATE;

  IF v_pay.id IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_NOT_FOUND: الدفعة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: record_payment_posted تحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_pay.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الدفعة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  IF v_pay.amount IS NULL OR v_pay.amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('payment', p_payment_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للدفعة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  v_debit_key := CASE WHEN v_pay.payment_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  v_journal := public.post_document_atomic(
    CASE WHEN v_pay.payment_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    p_payment_id,
    jsonb_build_object(
      'tenant_id', v_pay.tenant_id,
      'description', 'سداد رقم ' || COALESCE(v_pay.payment_number, p_payment_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', COALESCE(v_pay.amount,0), 'memo', 'تحصيل — ' || COALESCE(v_pay.payment_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', COALESCE(v_pay.amount,0), 'memo', 'ذمم العملاء — ' || COALESCE(v_pay.payment_number,''))
      )
    )
  );

  RETURN v_journal;
END;
$function$;
revoke all on function public.record_payment_posted(p_payment_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.record_payment_posted(p_payment_id uuid) to authenticated;

-- public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_tenant_deleted integer;
  v_orphan_deleted integer;
  v_disabled text;
  v_present integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;

  v_tenant_deleted := public.purge_old_activity_logs(p_tenant, p_retention_days, p_batch);
  v_orphan_deleted := public.purge_orphan_activity_logs(p_retention_days, p_batch);

  select count(*),
         string_agg(t.tgname, ', ') filter (where t.tgenabled <> 'O')
    into v_present, v_disabled
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and not t.tgisinternal;

  if v_present <> 3 then
    raise exception 'GUARD_MISSING: % of 3 guard triggers present after the purge', v_present using errcode = 'ZA003';
  end if;
  if v_disabled is not null then
    raise exception 'GUARD_DISABLED: % not enabled after the purge', v_disabled using errcode = 'ZA003';
  end if;

  return jsonb_build_object('tenant_rows_deleted', v_tenant_deleted,
                            'orphan_rows_deleted', v_orphan_deleted,
                            'guard', 'enabled');
end;
$function$;
revoke all on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;

-- public.settle_invoices_atomic(p_payload jsonb)
CREATE OR REPLACE FUNCTION public.settle_invoices_atomic(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_method text;
  v_customer uuid;
  v_payment_date date;
  v_register uuid;
  v_reference text;
  v_notes text;
  v_alloc jsonb;
  v_ids uuid[];
  v_inv record;
  v_amount numeric(15,2);
  v_due numeric(15,2);
  v_total numeric(15,2) := 0;
  v_payments jsonb := '[]'::jsonb;
  v_count int := 0;
BEGIN
  PERFORM set_config('app.writer', 'settle_invoices_atomic', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: settle_invoices_atomic تحتاج هوية مستخدم — مفيش تسوية بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسوية الفواتير تحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  v_customer := NULLIF(p_payload->>'customer_id','')::uuid;
  IF v_customer IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_REQUIRED: لازم تحديد العميل' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_register := NULLIF(p_payload->>'cash_register_id','')::uuid;
  v_reference := NULLIF(p_payload->>'reference_number','');
  v_notes := NULLIF(p_payload->>'notes','');

  IF jsonb_typeof(p_payload->'allocations') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_payload->'allocations') = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيعات في الطلب' USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF v_register IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: التسوية النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, v_register);
  END IF;

  -- ترتيب ثابت للقفل: نفس ترتيب id في كل الجلسات، فمفيش deadlock بين تسويتين متزامنتين.
  SELECT array_agg(DISTINCT (a->>'invoice_id')::uuid) INTO v_ids
    FROM jsonb_array_elements(p_payload->'allocations') a;
  IF v_ids IS NULL OR array_length(v_ids,1) <> jsonb_array_length(p_payload->'allocations') THEN
    RAISE EXCEPTION 'DUPLICATE_INVOICE: نفس الفاتورة متكررة في التوزيعات — اجمعها في توزيع واحد'
      USING ERRCODE = 'check_violation';
  END IF;

  PERFORM 1 FROM public.invoices i WHERE i.id = ANY(v_ids) ORDER BY i.id FOR UPDATE;

  FOR v_alloc IN SELECT a FROM jsonb_array_elements(p_payload->'allocations') a ORDER BY (a->>'invoice_id')::uuid LOOP
    v_amount := round(COALESCE((v_alloc->>'amount')::numeric, 0), 2);
    IF v_amount <= 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: توزيع بمبلغ غير موجب' USING ERRCODE = 'check_violation';
    END IF;

    SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
           COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
      INTO v_inv
      FROM public.invoices i WHERE i.id = (v_alloc->>'invoice_id')::uuid;
    IF v_inv.id IS NULL THEN
      RAISE EXCEPTION 'INVOICE_NOT_FOUND: فاتورة في التوزيعات غير موجودة (%)', v_alloc->>'invoice_id'
        USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.tenant_id IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: الفاتورة % بتاعة شركة تانية', v_inv.id USING ERRCODE = '42501';
    END IF;
    IF NOT public.is_approved_invoice(v_inv.status, v_inv.approval_status) THEN
      RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة % مش معتمدة', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.customer_id IS DISTINCT FROM v_customer THEN
      RAISE EXCEPTION 'CUSTOMER_MISMATCH: الفاتورة % لعميل تاني', v_inv.id USING ERRCODE = 'check_violation';
    END IF;

    v_due := v_inv.total_amount - v_inv.paid_amount;
    IF v_due <= 0 THEN
      RAISE EXCEPTION 'INVOICE_PAID: الفاتورة % مسددة بالكامل', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_amount > v_due + 0.01 THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: التوزيع على الفاتورة % أكبر من المتبقي (%)', v_inv.id, v_due
        USING ERRCODE = 'check_violation';
    END IF;

    v_payments := v_payments || jsonb_build_array(
      public._payment_row_and_journal(v_tenant, v_inv.id, v_amount, v_method,
        v_payment_date, v_reference, v_notes, v_register)
    );
    v_total := v_total + v_amount;
    v_count := v_count + 1;
  END LOOP;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيع صالح' USING ERRCODE = 'check_violation';
  END IF;

  RETURN jsonb_build_object('total', v_total, 'count', v_count, 'payments', v_payments);
END;
$function$;
revoke all on function public.settle_invoices_atomic(p_payload jsonb) from public, anon, authenticated, service_role;
grant execute on function public.settle_invoices_atomic(p_payload jsonb) to authenticated;

-- public.sync_payment_cash_movement()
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
revoke all on function public.sync_payment_cash_movement() from public, anon, authenticated, service_role;

-- public.ulim_effective(_override numeric, _role numeric)
CREATE OR REPLACE FUNCTION public.ulim_effective(_override numeric, _role numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is null then _role
    else _override
  end;
$function$;
revoke all on function public.ulim_effective(_override numeric, _role numeric) from public, anon, authenticated, service_role;

-- public.ulim_guard_customer_credit_ceiling()
CREATE OR REPLACE FUNCTION public.ulim_guard_customer_credit_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.credit_limit is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.credit_limit is not null and new.credit_limit < old.credit_limit then
      return new;                      -- lowering is not a raise; an equal value IS checked
    end if;
    -- old null -> a value is a raise too, so it falls through to the check
  end if;
  if public.ulim_is_service_call() then
    return new;
  end if;
  if auth.uid() is null then
    return new;
  end if;
  if not public.check_financial_limit(auth.uid(), 'credit_limit', new.credit_limit) then
    raise exception 'LIMIT_EXCEEDED: customer credit limit % is above the ceiling for user %',
      new.credit_limit, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;
revoke all on function public.ulim_guard_customer_credit_ceiling() from public, anon, authenticated, service_role;

-- public.ulim_guard_invoice_ceiling()
CREATE OR REPLACE FUNCTION public.ulim_guard_invoice_ceiling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.total_amount is null then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.total_amount is not null and new.total_amount < old.total_amount then
      return new;                      -- lowering is not a raise; an equal value IS checked, so a
                                       -- row already above the ceiling cannot be re-saved as it is
    end if;
  end if;
  if public.ulim_is_service_call() then
    return new;                        -- the server path, deliberately exempt
  end if;
  if auth.uid() is null then
    return new;                        -- internal/definer path with no session: nothing to check against
  end if;
  if not public.check_financial_limit(auth.uid(), 'invoice_amount', new.total_amount) then
    raise exception 'LIMIT_EXCEEDED: invoice total % is above the ceiling for user %',
      new.total_amount, auth.uid() using errcode = '42501';
  end if;
  return new;
end
$function$;
revoke all on function public.ulim_guard_invoice_ceiling() from public, anon, authenticated, service_role;

-- public.ulim_is_service_call()
CREATE OR REPLACE FUNCTION public.ulim_is_service_call()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_claims text;
begin
  if current_setting('role', true) = 'service_role' then
    return true;
  end if;
  v_claims := nullif(current_setting('request.jwt.claims', true), '');
  if v_claims is null then
    return false;
  end if;
  begin
    return coalesce(v_claims::jsonb ->> 'role', '') = 'service_role';
  exception when others then
    -- claims present but unreadable: not a service call, and not a usable session either.
    -- Raising here keeps the refusal an explicit auth error instead of a jsonb cast error
    -- escaping later from auth.uid().
    raise exception 'AUTH_REQUIRED' using errcode = '42501',
      hint = 'request.jwt.claims is not valid JSON';
  end;
end $function$;
revoke all on function public.ulim_is_service_call() from public, anon, authenticated, service_role;

-- public.ulim_state(_override numeric, _role numeric)
CREATE OR REPLACE FUNCTION public.ulim_state(_override numeric, _role numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case
    when _override is not null and _override = 0 then 'blocked'
    when public.ulim_effective(_override, _role) is null then 'unlimited'
    else 'limited'
  end;
$function$;
revoke all on function public.ulim_state(_override numeric, _role numeric) from public, anon, authenticated, service_role;

-- private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
CREATE OR REPLACE FUNCTION private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$

DECLARE
  v_caller uuid := auth.uid();
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RAISE EXCEPTION 'DOC_STATE_UNKNOWN_PARENT_TABLE: %', _parent USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT status::text, tenant_id FROM public.%I WHERE id = $1', _parent)
    INTO _status, _tenant USING _id;
  IF _status IS NULL THEN
    RAISE EXCEPTION 'DOC_STATE_PARENT_NOT_FOUND: % %', _parent, _id USING ERRCODE = '23503';
  END IF;
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة
  IF v_caller IS NOT NULL
     AND _tenant IS NOT NULL
     AND _tenant IS DISTINCT FROM public.get_current_tenant()
     AND NOT public.is_platform_admin(v_caller) THEN
    RAISE EXCEPTION 'DOC_STATE_TENANT_FORBIDDEN: المستند % مش تابع لشركة المنادي', _id
      USING ERRCODE = '42501';
  END IF;
END 
$function$;
revoke all on function private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid) from public, anon, authenticated, service_role;
grant execute on function private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid) to authenticated;
grant execute on function private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid) to service_role;

-- public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _tenant uuid;
  _role_id uuid;
  _max_amount numeric;
  _role_amount numeric;
  _override_amount numeric;
  _norm text;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null then
    return false;
  end if;

  _tenant := public.get_current_tenant();

  -- The tenant is not guessable. Before this, a call that arrived with no tenant fell through the
  -- tenant filter on every read below and took whichever row for this user came back first, which
  -- could be another tenant's row (measured: with only another tenant's override present, a 2500
  -- call against that 2000 row returned false; with no row at all it returned true). A caller with
  -- no tenant now gets an explicit refusal, and the reads below are bound to the tenant.
  if _tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; the 4-argument variant takes the tenant explicitly',
      _user_id using errcode = '22023';
  end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  -- An unknown metric name is a refusal, not a pass. Until 2026-12-08 this returned true, so a
  -- caller that mistyped the name was told "no limit" instead of getting an error.
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  -- a stopped user passes nothing above zero, whatever the three ceilings say
  if _o_susp is not null then
    return _value <= 0;
  end if;

  -- the role's ceiling, read first; an override, when set, wins over it either way
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc
  limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'invoice'  then max_invoice_amount
        when 'credit'   then max_credit_limit
        when 'discount' then max_discount_percentage
      end
    into _role_amount
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    else _o_disc
  end;
  _max_amount := public.ulim_effective(_override_amount, _role_amount);
  if _max_amount is null then
    return true;                 -- neither side sets a ceiling
  end if;
  return _value <= _max_amount;  -- 0 means nothing above zero passes
end;
$function$;
revoke all on function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric) from public, anon, authenticated, service_role;
grant execute on function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric) to authenticated;
grant execute on function public.check_financial_limit(_user_id uuid, _limit_type text, _value numeric) to service_role;

-- public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _override_amount numeric;
  _o_inv numeric;
  _o_cred numeric;
  _o_disc numeric;
  _o_susp timestamptz;
  _norm text;
begin
  -- Guard, explicit and in this order: service-role request -> allowed (server path);
  -- no session at all -> AUTH_REQUIRED; signed-in user -> own id, or admin. auth.uid() being
  -- empty is never read as "the server". current_user would answer the function owner here.
  if public.ulim_is_service_call() then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  -- The tenant is bound to the caller before the user is. Without this line a signed-in user can
  -- pass any tenant that is not theirs: every lookup below filters on it, every lookup misses, no
  -- ceiling is found, and the function returns true. The comparison is against the caller's own
  -- tenant, so it holds for admins too -- an admin may act on another user, never another tenant.
  -- What a null _tenant does, measured on this comparison rather than described from memory
  -- (IS DISTINCT FROM is false only when both sides are null or both are equal):
  --   caller has a tenant, _tenant null  -> guard fires: PERMISSION_DENIED
  --   caller has a tenant, _tenant other -> guard fires: PERMISSION_DENIED
  --   caller has no tenant, _tenant null -> the guard does NOT fire, because null is not distinct
  --     from null. The call goes on to the next check and, for the caller's own id or an admin,
  --     reaches "if _user_id is null or _tenant is null then return false" and returns false.
  -- get_current_tenant() returns null exactly when auth.uid() is null or the caller has no default
  -- row in public.user_tenants. So a null tenant sent by a caller who has one is refused, and a null
  -- tenant sent by a caller who has none answers false. Neither case reads as "allow".
  elsif _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  elsif _user_id is distinct from auth.uid()
        and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  if _user_id is null or _tenant is null then return false; end if;

  _norm := case
    when _limit_type in ('invoice', 'invoice_amount') then 'invoice'
    when _limit_type in ('credit', 'credit_limit')   then 'credit'
    when _limit_type in ('discount')                 then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: % (known: invoice, invoice_amount, credit, credit_limit, discount)',
      _limit_type using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end
    into _role_value
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    limit 1;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;               -- neither side sets a ceiling
  end if;
  return _amount <= _max_value;
end;
$function$;
revoke all on function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric) from public, anon, authenticated, service_role;
grant execute on function public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric) to service_role;

-- public.create_journal_for_delivery_note(_delivery_id uuid)
CREATE OR REPLACE FUNCTION public.create_journal_for_delivery_note(_delivery_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT dn.tenant_id INTO v_doc_tenant
      FROM public.delivery_notes dn
     WHERE dn.id = _delivery_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: delivery_note % مش تابع لشركة المنادي', _delivery_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'delivery_note' AND source_id = _delivery_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, delivery_number, delivery_date, posted_by, status
  INTO _dn FROM public.delivery_notes WHERE id = _delivery_id;
  IF _dn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_found');
  END IF;
  IF _dn.status <> 'delivered' THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_posted');
  END IF;

  SELECT COALESCE(SUM(dni.delivered_qty * COALESCE(p.cost_price, 0)), 0)::numeric(18,2)
  INTO _total_cost
  FROM public.delivery_note_items dni
  LEFT JOIN public.products p ON p.id = dni.product_id
  WHERE dni.delivery_id = _delivery_id;

  IF _total_cost <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_cost_delivery');
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _dn.tenant_id
     AND _dn.delivery_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_dn.tenant_id, _period_id, _dn.delivery_date,
          'تسليم بضاعة: ' || _dn.delivery_number,
          'delivery_note', _delivery_id, _dn.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS — ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out — ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;
revoke all on function public.create_journal_for_delivery_note(_delivery_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.create_journal_for_delivery_note(_delivery_id uuid) to service_role;

-- public.create_journal_for_goods_receipt(_receipt_id uuid)
CREATE OR REPLACE FUNCTION public.create_journal_for_goods_receipt(_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.goods_receipts gr
     WHERE gr.id = _receipt_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: goods_receipt % مش تابع لشركة المنادي', _receipt_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'goods_receipt' AND source_id = _receipt_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, receipt_number, received_date, posted_by
  INTO _gr FROM public.goods_receipts WHERE id = _receipt_id AND status = 'posted';
  IF _gr.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'receipt_not_posted');
  END IF;

  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
  INTO _total FROM public.goods_receipt_items WHERE receipt_id = _receipt_id;

  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_value_receipt');
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _gr.tenant_id
     AND _gr.received_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_gr.tenant_id, _period_id, _gr.received_date,
          'استلام بضاعة: ' || _gr.receipt_number,
          'goods_receipt', _receipt_id, _gr.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in — ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing — ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;
revoke all on function public.create_journal_for_goods_receipt(_receipt_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.create_journal_for_goods_receipt(_receipt_id uuid) to service_role;

-- public.ensure_credit_note_posting_accounts()
CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;
revoke all on function public.ensure_credit_note_posting_accounts() from public, anon, authenticated, service_role;

-- public.ensure_logistics_posting_accounts()
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',             '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;
revoke all on function public.ensure_logistics_posting_accounts() from public, anon, authenticated, service_role;
grant execute on function public.ensure_logistics_posting_accounts() to authenticated;

-- public.generate_cash_transaction_number()
CREATE OR REPLACE FUNCTION public.generate_cash_transaction_number()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.transaction_number IS NULL OR NEW.transaction_number = '' THEN
    NEW.transaction_number := 'TXN-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || LPAD(NEXTVAL('cash_txn_seq')::TEXT, 4, '0');
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.generate_cash_transaction_number() from public, anon, authenticated, service_role;
grant execute on function public.generate_cash_transaction_number() to authenticated;

-- public.generate_expense_number()
CREATE OR REPLACE FUNCTION public.generate_expense_number()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.expense_number IS NULL OR NEW.expense_number = '' THEN
    NEW.expense_number := 'EXP-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || LPAD(NEXTVAL('expense_seq')::TEXT, 4, '0');
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.generate_expense_number() from public, anon, authenticated, service_role;
grant execute on function public.generate_expense_number() to authenticated;

-- public.get_ar_aging_mv()
CREATE OR REPLACE FUNCTION public.get_ar_aging_mv()
 RETURNS SETOF extensions.mv_ar_aging
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_ar_aging WHERE tenant_id = get_current_tenant() ORDER BY total_outstanding DESC;
$function$;
revoke all on function public.get_ar_aging_mv() from public, anon, authenticated, service_role;
grant execute on function public.get_ar_aging_mv() to authenticated;

-- public.get_inventory_valuation_mv()
CREATE OR REPLACE FUNCTION public.get_inventory_valuation_mv()
 RETURNS SETOF extensions.mv_inventory_valuation
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_inventory_valuation WHERE tenant_id = get_current_tenant() ORDER BY valuation DESC;
$function$;
revoke all on function public.get_inventory_valuation_mv() from public, anon, authenticated, service_role;
grant execute on function public.get_inventory_valuation_mv() to authenticated;

-- public.get_sales_summary_mv()
CREATE OR REPLACE FUNCTION public.get_sales_summary_mv()
 RETURNS SETOF extensions.mv_sales_summary
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_sales_summary WHERE tenant_id = get_current_tenant() ORDER BY month DESC;
$function$;
revoke all on function public.get_sales_summary_mv() from public, anon, authenticated, service_role;
grant execute on function public.get_sales_summary_mv() to authenticated;

-- public.get_user_limits(_user_id uuid)
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_suspended timestamptz;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- Guard, explicit and in this order:
  --   (a) server path: the request carries the service role -> the caller picks the target user;
  --   (b) no session at all -> AUTH_REQUIRED, refused outright (not "anonymous, so allow");
  --   (c) signed-in caller -> admin only, and the tenant must be known.
  -- A ceiling read takes a user id, so it is an admin read: a normal account cannot ask for
  -- anyone's ceilings, its own included. A user's own row stays reachable through the table's
  -- RLS policy (ulo_select_self_or_admin) if a "my ceilings" view is ever built.
  -- current_user is NOT usable for (a): inside a security definer function it is the function
  -- owner, not the caller, so the check would always answer "owner".
  if public.ulim_is_service_call() then
    v_tenant := public.get_current_tenant();
  else
    if v_actor is null then
      raise exception 'AUTH_REQUIRED' using errcode = '42501';
    end if;
    if not public.has_role(v_actor, 'admin'::public.app_role) then
      raise exception 'PERMISSION_DENIED' using errcode = '42501';
    end if;
    v_tenant := public.get_current_tenant();
    if v_tenant is null then
      raise exception 'NO_TENANT' using errcode = '42501';
    end if;
  end if;

  -- No tenant, no answer. A call with no user identity (a service-key call with no subject) has no
  -- tenant to read against, and the filter on the three reads below used to be dropped for it, so it
  -- returned whichever row for this user came back first -- possibly another tenant's (measured: a
  -- service call read 100, the other tenant's row, while the row that applied was 2000). Refused.
  if v_tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; a server call has to carry the user identity it reads for',
      _user_id using errcode = '22023';
  end if;

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = v_tenant
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and tenant_id = v_tenant
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into v_o_inv, v_o_cred, v_o_disc, v_suspended
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = v_tenant
  limit 1;
  -- a kept-but-cleared row (all three NULL) is not an override
  v_has := found and (v_o_inv is not null or v_o_cred is not null or v_o_disc is not null);

  -- the same function the checker uses, so what is shown is what is enforced
  v_eff_inv  := public.ulim_effective(v_o_inv,  v_role_inv);
  v_eff_cred := public.ulim_effective(v_o_cred, v_role_cred);
  v_eff_disc := public.ulim_effective(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'suspended', v_suspended is not null,
    -- blocked is the effective ceiling being 0, from either side: an override of 0 and a role
    -- ceiling of 0 both block every value above zero
    -- to check_financial_limit, and a kept-but-cleared row inherits (state 'limited'/'unlimited',
    -- never 'blocked').
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,
                                  'state', public.ulim_state(v_o_inv,  v_role_inv),
                                  'blocked', public.ulim_state(v_o_inv,  v_role_inv) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_inv,  v_role_inv) = 'unlimited'),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred,
                                  'state', public.ulim_state(v_o_cred, v_role_cred),
                                  'blocked', public.ulim_state(v_o_cred, v_role_cred) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_cred, v_role_cred) = 'unlimited'),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc,
                                  'state', public.ulim_state(v_o_disc, v_role_disc),
                                  'blocked', public.ulim_state(v_o_disc, v_role_disc) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_disc, v_role_disc) = 'unlimited')
  );
end;
$function$;
revoke all on function public.get_user_limits(_user_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_user_limits(_user_id uuid) to authenticated;
grant execute on function public.get_user_limits(_user_id uuid) to service_role;

-- public.is_tenant_member(_user_id uuid, _tenant_id uuid)
CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare
      v_caller uuid := auth.uid();
    begin
      if v_caller is not null
         and _user_id is distinct from v_caller
         and _tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(v_caller) then
        raise exception 'TENANT_MEMBERSHIP_QUERY_FORBIDDEN: الاستعلام عن عضوية مستخدم في شركة تانية'
          using errcode = '42501';
      end if;

      return exists (
        select 1 from public.user_tenants
        where user_id = _user_id and tenant_id = _tenant_id
      );
    end;
    $function$;
revoke all on function public.is_tenant_member(_user_id uuid, _tenant_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.is_tenant_member(_user_id uuid, _tenant_id uuid) to authenticated;

-- public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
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
  v_doc_table text; v_doc_tenant uuid; v_doc_rows int;
  v_constraint text;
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

  -- GAP 3 (company match): the document itself must belong to the company being posted into.
  -- p_context->>'tenant_id' is caller-supplied, so it proves nothing about the document.
  v_doc_table := CASE p_source_type
                   WHEN 'invoice' THEN 'invoices'
                   WHEN 'expense' THEN 'expenses'
                   WHEN 'payment' THEN 'payments'
                 END;
  IF v_doc_table IS NULL THEN
    RAISE EXCEPTION 'SOURCE_UNMAPPED: نوع المستند % مالوش جدول معروف — الترحيل مرفوض بدل ما يترحّل بلا تحقق شركة', p_source_type
      USING ERRCODE = 'check_violation';
  END IF;
  -- ثلاث حالات مختلفة، وكل واحدة ليها رسالة وERRCODE مختلف:
  --   (أ) مفيش صف خالص            → SOURCE_NOT_FOUND
  --   (ب) صف موجود وtenant_id NULL → SOURCE_TENANT_NULL (مستند بلا شركة — عيب بيانات،
  --       مش مستند مش موجود، ومينفعش يترحّل في شركة عشوائية)
  --   (ج) صف موجود لشركة تانية     → TENANT_MISMATCH
  EXECUTE format('SELECT tenant_id FROM public.%I WHERE id = $1', v_doc_table)
     INTO v_doc_tenant USING p_source_id;
  GET DIAGNOSTICS v_doc_rows = ROW_COUNT;   -- أدق من FOUND مع EXECUTE
  IF v_doc_rows = 0 THEN
    RAISE EXCEPTION 'SOURCE_NOT_FOUND: المستند % (%) مش موجود', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS NULL THEN
    RAISE EXCEPTION 'SOURCE_TENANT_NULL: المستند % (%) موجود بلا شركة (tenant_id = NULL) — حالة مش واردة على المخطط الحالي (tenant_id NOT NULL في invoices/expenses/payments)؛ بتظهر بس لو القيد اتشال', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: المستند بتاع شركة تانية (%) — الترحيل في الشركة % مرفوض', v_doc_tenant, v_tenant
      USING ERRCODE = '42501';
  END IF;

  -- GAP 2 (idempotency): serialise concurrent postings of the same document, so two sessions
  -- cannot both pass the pre-check below. Released automatically at commit/rollback.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_tenant::text || '|' || p_source_type || '|' || p_source_id::text, 0));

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
     AND status = 'open' AND is_closed IS NOT TRUE   -- الشرطين مع بعض: status وis_closed (فيه trigger بيزامنهم)
   ORDER BY start_date DESC LIMIT 1
     FOR SHARE;   -- GAP 1: hold the period row until commit, so a concurrent close waits for us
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
  EXCEPTION
    WHEN unique_violation THEN
      -- GAP 2 belt and braces: if the log row was inserted by another session between our
      -- pre-check and our insert, this block is rolled back with our journal and we return
      -- the journal that won, instead of failing the caller.
      -- مقصورة على الفهرس المتوقع uq_dpl_source_event: أي تعارض تاني (زي journal_number)
      -- بيتصعّد زي ما هو، مش بيتحول لنجاح.
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint IS DISTINCT FROM 'uq_dpl_source_event' THEN RAISE; END IF;
      SELECT journal_id INTO v_existing
        FROM public.document_posting_log
       WHERE tenant_id = v_tenant AND document_type = p_source_type
         AND document_id = p_source_id
         AND COALESCE(reason,'') = COALESCE(p_event,'')
         AND status = 'posted'
       LIMIT 1;
      IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;
      RAISE;
    WHEN OTHERS THEN
      PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
      RAISE;
  END;
END;
$function$;
revoke all on function public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb) from public, anon, authenticated, service_role;
grant execute on function public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb) to service_role;

-- public.prevent_posted_payment_mutation()
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;
revoke all on function public.prevent_posted_payment_mutation() from public, anon, authenticated, service_role;
grant execute on function public.prevent_posted_payment_mutation() to authenticated;

-- public.purge_old_audit_records()
CREATE OR REPLACE FUNCTION public.purge_old_audit_records()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '365 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;
revoke all on function public.purge_old_audit_records() from public, anon, authenticated, service_role;
grant execute on function public.purge_old_audit_records() to nazra_retention;

-- public.save_role_section_permissions(_role_id uuid, _changes jsonb)
CREATE OR REPLACE FUNCTION public.save_role_section_permissions(_role_id uuid, _changes jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_role_tenant uuid;
  v_section text;
  v_flags jsonb;
  v_before jsonb;
  v_after jsonb;
  v_changed int := 0;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  select tenant_id into v_role_tenant from public.custom_roles where id = _role_id;
  if v_role_tenant is null or v_role_tenant <> v_tenant then
    raise exception 'ROLE_NOT_IN_TENANT';
  end if;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_before
    from public.role_section_permissions
   where role_id = _role_id;

  for v_section, v_flags in select * from jsonb_each(_changes) loop
    insert into public.role_section_permissions
      (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
    values (
      _role_id, v_section, v_tenant,
      coalesce((v_flags->>'view')::boolean, false),
      coalesce((v_flags->>'create')::boolean, false),
      coalesce((v_flags->>'edit')::boolean, false),
      coalesce((v_flags->>'delete')::boolean, false))
    on conflict (role_id, section) do update set
      tenant_id  = v_tenant,
      can_view   = excluded.can_view,
      can_create = excluded.can_create,
      can_edit   = excluded.can_edit,
      can_delete = excluded.can_delete;

    v_changed := v_changed + 1;
  end loop;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_after
    from public.role_section_permissions
   where role_id = _role_id;

  insert into public.activity_logs (tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values)
  values (v_tenant, auth.uid(), 'role_permissions.update', 'custom_role', _role_id::text,
          (select name from public.custom_roles where id = _role_id), v_before, v_after);

  return jsonb_build_object('ok', true, 'changed', v_changed);
end;
$function$;
revoke all on function public.save_role_section_permissions(_role_id uuid, _changes jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_role_section_permissions(_role_id uuid, _changes jsonb) to authenticated;

-- public.save_user_limits(_user_id uuid, _limits jsonb)
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
  v_suspended timestamptz;
begin
  -- Guard: a write must be attributable to a real signed-in admin, because v_actor is what the
  -- audit_trail rows name. No session -> AUTH_REQUIRED. There is deliberately no service-role
  -- write path here: a server job would leave the audit trail with no human actor. If the server
  -- ever needs to write limits, that is a decision to take first, not a silent branch.
  if v_actor is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  -- Serialise two admins saving the same user. Without this, SELECT ... FOR UPDATE locks nothing
  -- when the row does not exist yet: both transactions insert, and the audit row of the one that
  -- loses says INSERT with before = null over a row that was already there. The audit trail is the
  -- deliverable here, so the row has to be true.
  -- The key is the pair, not a constant: the table name as a namespace, then tenant and user, so two
  -- different users never wait on each other and this cannot collide with another feature's lock.
  -- One lock per save, released at commit.
  perform pg_advisory_xact_lock(
    hashtextextended('user_limit_overrides:' || v_tenant::text || ':' || _user_id::text, 0)
  );

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;
  v_suspended  := case when v_existed then v_old.suspended_at end;

  -- Any key outside the four keys this file's contract documents is refused, not skipped. Until
  -- 2026-12-08 the loop below ignored it silently, so a caller that sent 'invoices' or 'creditLimit'
  -- got a success with nothing written for that key. Refusing is the right behaviour: the caller
  -- learns which key it sent instead of getting a silent no-op.
  -- 'suspended' was left out of this list when the rejection was added on 2026-12-08. That was a bug
  -- of ours, not a design: the contract above documents "suspended", the panel sends it, and the
  -- check refused it, so every save carrying the stop switch raised UNKNOWN_LIMIT_KEY before any
  -- write and the suspended branch below could never run. All four documented keys are allowed here
  -- now; every other key is still refused, and the message still names the key that was sent.
  for v_key in select jsonb_object_keys(_limits) loop
    if v_key not in ('invoice', 'credit', 'discount', 'suspended') then
      raise exception 'UNKNOWN_LIMIT_KEY: % (known: invoice, credit, discount, suspended)', v_key using errcode = '22023';
    end if;
  end loop;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  -- the stop switch: one boolean, one write, and the ceilings are never touched by it
  if _limits ? 'suspended' then
    v_val := _limits -> 'suspended';
    if jsonb_typeof(v_val) = 'null' then
      v_suspended := null;
    elsif jsonb_typeof(v_val) = 'boolean' then
      v_suspended := case when (v_val)::text::boolean then coalesce(v_suspended, now()) else null end;
    else
      raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
    end if;
  end if;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    -- No DELETE. All three NULL already means "inherit every ceiling", so clearing is a value
    -- change on the existing row: the three columns go NULL, cleared_at marks when, and the
    -- change is audited as UPDATE with the columns listed. The unique (tenant_id, user_id) key
    -- keeps this at one row per user, so clearing cannot accumulate rows.
    if not v_existed and v_suspended is not null then
      insert into public.user_limit_overrides (tenant_id, user_id, created_by, suspended_at)
      values (v_tenant, _user_id, v_actor, v_suspended)
      on conflict (tenant_id, user_id) do update
         set suspended_at = excluded.suspended_at,
             updated_at = now()
      returning * into v_new;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
    end if;
    if v_existed then
      update public.user_limit_overrides
         set max_invoice_amount = null,
             max_credit_limit = null,
             max_discount_percentage = null,
             cleared_at = now(),
             suspended_at = v_suspended
       where id = v_old.id
       returning * into v_new;
      if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
        insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
        values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
                (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                  where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
      end if;
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc,
           cleared_at = null,
           suspended_at = v_suspended
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    -- Second belt: the advisory lock above already serialises two admins saving the same user, so
    -- this clause should never fire. It stays so that a write arriving from any other path turns
    -- into an update instead of a 23505.
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by, cleared_at, suspended_at)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor, null, v_suspended)
    on conflict (tenant_id, user_id) do update
       set max_invoice_amount = excluded.max_invoice_amount,
           max_credit_limit = excluded.max_credit_limit,
           max_discount_percentage = excluded.max_discount_percentage,
           cleared_at = null,
           suspended_at = excluded.suspended_at,
           updated_at = now()
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;
revoke all on function public.save_user_limits(_user_id uuid, _limits jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_user_limits(_user_id uuid, _limits jsonb) to authenticated;

-- public.touch_user_limit_overrides()
CREATE OR REPLACE FUNCTION public.touch_user_limit_overrides()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  new.updated_at := now();
  return new;
end $function$;
revoke all on function public.touch_user_limit_overrides() from public, anon, authenticated, service_role;
grant execute on function public.touch_user_limit_overrides() to authenticated;
grant execute on function public.touch_user_limit_overrides() to service_role;


-- ---- triggers that exist only on live ------------------------------------
drop trigger if exists activity_logs_no_delete on public.activity_logs;
CREATE TRIGGER activity_logs_no_delete BEFORE DELETE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();
drop trigger if exists activity_logs_no_truncate on public.activity_logs;
CREATE TRIGGER activity_logs_no_truncate BEFORE TRUNCATE ON public.activity_logs FOR EACH STATEMENT EXECUTE FUNCTION activity_logs_append_only();
drop trigger if exists activity_logs_no_update on public.activity_logs;
CREATE TRIGGER activity_logs_no_update BEFORE UPDATE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();
drop trigger if exists activity_logs_redact on public.activity_logs;
CREATE TRIGGER activity_logs_redact BEFORE INSERT ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_redact();
drop trigger if exists audit_trail_no_delete on public.audit_trail;
CREATE TRIGGER audit_trail_no_delete BEFORE DELETE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();
drop trigger if exists audit_trail_no_truncate on public.audit_trail;
CREATE TRIGGER audit_trail_no_truncate BEFORE TRUNCATE ON public.audit_trail FOR EACH STATEMENT EXECUTE FUNCTION audit_trail_append_only();
drop trigger if exists audit_trail_no_update on public.audit_trail;
CREATE TRIGGER audit_trail_no_update BEFORE UPDATE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();
drop trigger if exists audit_trail_redact on public.audit_trail;
CREATE TRIGGER audit_trail_redact BEFORE INSERT ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_redact();
drop trigger if exists zzz_guard_customer_credit_ceiling on public.customers;
CREATE TRIGGER zzz_guard_customer_credit_ceiling BEFORE INSERT OR UPDATE OF credit_limit ON public.customers FOR EACH ROW EXECUTE FUNCTION ulim_guard_customer_credit_ceiling();
drop trigger if exists trg_block_client_expense_status on public.expenses;
CREATE TRIGGER trg_block_client_expense_status BEFORE UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION block_client_expense_status_change();
drop trigger if exists trg_force_client_expense_pending on public.expenses;
CREATE TRIGGER trg_force_client_expense_pending BEFORE INSERT ON public.expenses FOR EACH ROW EXECUTE FUNCTION force_client_expense_pending();
drop trigger if exists zzz_guard_invoice_ceiling on public.invoices;
CREATE TRIGGER zzz_guard_invoice_ceiling BEFORE INSERT OR UPDATE OF total_amount ON public.invoices FOR EACH ROW EXECUTE FUNCTION ulim_guard_invoice_ceiling();
drop trigger if exists migration_log_no_delete on public.migration_log;
CREATE TRIGGER migration_log_no_delete BEFORE DELETE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_no_truncate on public.migration_log;
CREATE TRIGGER migration_log_no_truncate BEFORE TRUNCATE ON public.migration_log FOR EACH STATEMENT EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_no_update on public.migration_log;
CREATE TRIGGER migration_log_no_update BEFORE UPDATE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_stamp on public.migration_log;
CREATE TRIGGER migration_log_stamp BEFORE INSERT ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_stamp();
drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
CREATE TRIGGER trg_guard_payment_customer_matches_invoice BEFORE INSERT OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION guard_payment_customer_matches_invoice();
drop trigger if exists trg_sync_payment_cash_movement on public.payments;
CREATE TRIGGER trg_sync_payment_cash_movement AFTER INSERT OR DELETE ON public.payments FOR EACH ROW EXECUTE FUNCTION sync_payment_cash_movement();

-- ---- policies that exist on live and not (identically) on the build ---------
drop policy if exists activity_logs_tenant_restrict_delete on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs as restrictive for delete to anon, authenticated using (false);
drop policy if exists activity_logs_tenant_restrict_update on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs as restrictive for update to anon, authenticated using (false) with check (false);
drop policy if exists tenant_activity_insert on public.activity_logs;
create policy tenant_activity_insert on public.activity_logs for insert to authenticated with check (((tenant_id = get_current_tenant()) AND (user_id = auth.uid())));
drop policy if exists zzz_no_direct_cash_tx_insert on public.cash_transactions;
create policy zzz_no_direct_cash_tx_insert on public.cash_transactions as restrictive for insert to authenticated with check (false);
drop policy if exists zzz_no_direct_payment_insert on public.payments;
create policy zzz_no_direct_payment_insert on public.payments as restrictive for insert to authenticated with check (false);
drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides for select to public using (((tenant_id = get_current_tenant()) AND ((user_id = auth.uid()) OR has_role(auth.uid(), 'admin'::app_role))));
drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides for all to public using ((has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant()))) with check ((has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant())));

-- ---- table grants --------------------------------------------------------
grant DELETE on table public._backfill_20261205_sales_role to authenticated;
grant INSERT on table public._backfill_20261205_sales_role to authenticated;
grant REFERENCES on table public._backfill_20261205_sales_role to authenticated;
grant SELECT on table public._backfill_20261205_sales_role to authenticated;
grant TRIGGER on table public._backfill_20261205_sales_role to authenticated;
grant TRUNCATE on table public._backfill_20261205_sales_role to authenticated;
grant UPDATE on table public._backfill_20261205_sales_role to authenticated;
grant DELETE on table public._backfill_20261205_sales_role to postgres;
grant INSERT on table public._backfill_20261205_sales_role to postgres;
grant REFERENCES on table public._backfill_20261205_sales_role to postgres;
grant SELECT on table public._backfill_20261205_sales_role to postgres;
grant TRIGGER on table public._backfill_20261205_sales_role to postgres;
grant TRUNCATE on table public._backfill_20261205_sales_role to postgres;
grant UPDATE on table public._backfill_20261205_sales_role to postgres;
grant DELETE on table public._backfill_20261205_sales_role to service_role;
grant INSERT on table public._backfill_20261205_sales_role to service_role;
grant REFERENCES on table public._backfill_20261205_sales_role to service_role;
grant SELECT on table public._backfill_20261205_sales_role to service_role;
grant TRIGGER on table public._backfill_20261205_sales_role to service_role;
grant TRUNCATE on table public._backfill_20261205_sales_role to service_role;
grant UPDATE on table public._backfill_20261205_sales_role to service_role;
grant DELETE on table public.migration_log to postgres;
grant INSERT on table public.migration_log to postgres;
grant REFERENCES on table public.migration_log to postgres;
grant SELECT on table public.migration_log to postgres;
grant TRIGGER on table public.migration_log to postgres;
grant TRUNCATE on table public.migration_log to postgres;
grant UPDATE on table public.migration_log to postgres;
grant DELETE on table public.migration_log to service_role;
grant INSERT on table public.migration_log to service_role;
grant REFERENCES on table public.migration_log to service_role;
grant SELECT on table public.migration_log to service_role;
grant TRIGGER on table public.migration_log to service_role;
grant TRUNCATE on table public.migration_log to service_role;
grant UPDATE on table public.migration_log to service_role;

-- Deliberately NOT copied from live: anon holds REFERENCES/TRIGGER/TRUNCATE on
-- these views. Not meaningful on a view; live needs the revoke, not the copy.

-- grants the migrations add that live does not have
revoke DELETE on table public.activity_logs from authenticated;
revoke INSERT on table public.activity_logs from authenticated;
revoke REFERENCES on table public.activity_logs from authenticated;
revoke SELECT on table public.activity_logs from authenticated;
revoke TRIGGER on table public.activity_logs from authenticated;
revoke TRUNCATE on table public.activity_logs from authenticated;
revoke UPDATE on table public.activity_logs from authenticated;
revoke DELETE on table public.audit_trail from authenticated;
revoke INSERT on table public.audit_trail from authenticated;
revoke REFERENCES on table public.audit_trail from authenticated;
revoke TRIGGER on table public.audit_trail from authenticated;
revoke TRUNCATE on table public.audit_trail from authenticated;
revoke UPDATE on table public.audit_trail from authenticated;
revoke DELETE on table public.customers_safe from authenticated;
revoke INSERT on table public.customers_safe from authenticated;
revoke REFERENCES on table public.customers_safe from authenticated;
revoke SELECT on table public.customers_safe from authenticated;
revoke TRIGGER on table public.customers_safe from authenticated;
revoke TRUNCATE on table public.customers_safe from authenticated;
revoke UPDATE on table public.customers_safe from authenticated;
revoke DELETE on table public.customers_safe from service_role;
revoke INSERT on table public.customers_safe from service_role;
revoke REFERENCES on table public.customers_safe from service_role;
revoke SELECT on table public.customers_safe from service_role;
revoke TRIGGER on table public.customers_safe from service_role;
revoke TRUNCATE on table public.customers_safe from service_role;
revoke UPDATE on table public.customers_safe from service_role;
revoke DELETE on table public.employees_safe from authenticated;
revoke INSERT on table public.employees_safe from authenticated;
revoke REFERENCES on table public.employees_safe from authenticated;
revoke SELECT on table public.employees_safe from authenticated;
revoke TRIGGER on table public.employees_safe from authenticated;
revoke TRUNCATE on table public.employees_safe from authenticated;
revoke UPDATE on table public.employees_safe from authenticated;
revoke DELETE on table public.employees_safe from service_role;
revoke INSERT on table public.employees_safe from service_role;
revoke REFERENCES on table public.employees_safe from service_role;
revoke SELECT on table public.employees_safe from service_role;
revoke TRIGGER on table public.employees_safe from service_role;
revoke TRUNCATE on table public.employees_safe from service_role;
revoke UPDATE on table public.employees_safe from service_role;
revoke DELETE on table public.event_dispatcher_backlog from authenticated;
revoke INSERT on table public.event_dispatcher_backlog from authenticated;
revoke REFERENCES on table public.event_dispatcher_backlog from authenticated;
revoke SELECT on table public.event_dispatcher_backlog from authenticated;
revoke TRIGGER on table public.event_dispatcher_backlog from authenticated;
revoke TRUNCATE on table public.event_dispatcher_backlog from authenticated;
revoke UPDATE on table public.event_dispatcher_backlog from authenticated;
revoke DELETE on table public.event_dispatcher_backlog from service_role;
revoke INSERT on table public.event_dispatcher_backlog from service_role;
revoke REFERENCES on table public.event_dispatcher_backlog from service_role;
revoke SELECT on table public.event_dispatcher_backlog from service_role;
revoke TRIGGER on table public.event_dispatcher_backlog from service_role;
revoke TRUNCATE on table public.event_dispatcher_backlog from service_role;
revoke UPDATE on table public.event_dispatcher_backlog from service_role;
revoke DELETE on table public.event_dispatcher_metrics from authenticated;
revoke INSERT on table public.event_dispatcher_metrics from authenticated;
revoke REFERENCES on table public.event_dispatcher_metrics from authenticated;
revoke SELECT on table public.event_dispatcher_metrics from authenticated;
revoke TRIGGER on table public.event_dispatcher_metrics from authenticated;
revoke TRUNCATE on table public.event_dispatcher_metrics from authenticated;
revoke UPDATE on table public.event_dispatcher_metrics from authenticated;
revoke DELETE on table public.event_dispatcher_metrics from service_role;
revoke INSERT on table public.event_dispatcher_metrics from service_role;
revoke REFERENCES on table public.event_dispatcher_metrics from service_role;
revoke SELECT on table public.event_dispatcher_metrics from service_role;
revoke TRIGGER on table public.event_dispatcher_metrics from service_role;
revoke TRUNCATE on table public.event_dispatcher_metrics from service_role;
revoke UPDATE on table public.event_dispatcher_metrics from service_role;
revoke DELETE on table public.invoice_item_returns_summary from authenticated;
revoke INSERT on table public.invoice_item_returns_summary from authenticated;
revoke REFERENCES on table public.invoice_item_returns_summary from authenticated;
revoke SELECT on table public.invoice_item_returns_summary from authenticated;
revoke TRIGGER on table public.invoice_item_returns_summary from authenticated;
revoke TRUNCATE on table public.invoice_item_returns_summary from authenticated;
revoke UPDATE on table public.invoice_item_returns_summary from authenticated;
revoke DELETE on table public.invoice_item_returns_summary from service_role;
revoke INSERT on table public.invoice_item_returns_summary from service_role;
revoke REFERENCES on table public.invoice_item_returns_summary from service_role;
revoke SELECT on table public.invoice_item_returns_summary from service_role;
revoke TRIGGER on table public.invoice_item_returns_summary from service_role;
revoke TRUNCATE on table public.invoice_item_returns_summary from service_role;
revoke UPDATE on table public.invoice_item_returns_summary from service_role;
revoke DELETE on table public.security_dashboard from authenticated;
revoke INSERT on table public.security_dashboard from authenticated;
revoke REFERENCES on table public.security_dashboard from authenticated;
revoke SELECT on table public.security_dashboard from authenticated;
revoke TRIGGER on table public.security_dashboard from authenticated;
revoke TRUNCATE on table public.security_dashboard from authenticated;
revoke UPDATE on table public.security_dashboard from authenticated;
revoke DELETE on table public.security_dashboard from service_role;
revoke INSERT on table public.security_dashboard from service_role;
revoke REFERENCES on table public.security_dashboard from service_role;
revoke SELECT on table public.security_dashboard from service_role;
revoke TRIGGER on table public.security_dashboard from service_role;
revoke TRUNCATE on table public.security_dashboard from service_role;
revoke UPDATE on table public.security_dashboard from service_role;
revoke DELETE on table public.suppliers_safe from authenticated;
revoke INSERT on table public.suppliers_safe from authenticated;
revoke REFERENCES on table public.suppliers_safe from authenticated;
revoke SELECT on table public.suppliers_safe from authenticated;
revoke TRIGGER on table public.suppliers_safe from authenticated;
revoke TRUNCATE on table public.suppliers_safe from authenticated;
revoke UPDATE on table public.suppliers_safe from authenticated;
revoke DELETE on table public.suppliers_safe from service_role;
revoke INSERT on table public.suppliers_safe from service_role;
revoke REFERENCES on table public.suppliers_safe from service_role;
revoke SELECT on table public.suppliers_safe from service_role;
revoke TRIGGER on table public.suppliers_safe from service_role;
revoke TRUNCATE on table public.suppliers_safe from service_role;
revoke UPDATE on table public.suppliers_safe from service_role;
revoke DELETE on table public.suspicious_activities from authenticated;
revoke INSERT on table public.suspicious_activities from authenticated;
revoke REFERENCES on table public.suspicious_activities from authenticated;
revoke SELECT on table public.suspicious_activities from authenticated;
revoke TRIGGER on table public.suspicious_activities from authenticated;
revoke TRUNCATE on table public.suspicious_activities from authenticated;
revoke UPDATE on table public.suspicious_activities from authenticated;
revoke DELETE on table public.suspicious_activities from service_role;
revoke INSERT on table public.suspicious_activities from service_role;
revoke REFERENCES on table public.suspicious_activities from service_role;
revoke SELECT on table public.suspicious_activities from service_role;
revoke TRIGGER on table public.suspicious_activities from service_role;
revoke TRUNCATE on table public.suspicious_activities from service_role;
revoke UPDATE on table public.suspicious_activities from service_role;
revoke DELETE on table public.user_2fa_status from authenticated;
revoke INSERT on table public.user_2fa_status from authenticated;
revoke REFERENCES on table public.user_2fa_status from authenticated;
revoke SELECT on table public.user_2fa_status from authenticated;
revoke TRIGGER on table public.user_2fa_status from authenticated;
revoke TRUNCATE on table public.user_2fa_status from authenticated;
revoke UPDATE on table public.user_2fa_status from authenticated;
revoke DELETE on table public.user_2fa_status from service_role;
revoke INSERT on table public.user_2fa_status from service_role;
revoke REFERENCES on table public.user_2fa_status from service_role;
revoke SELECT on table public.user_2fa_status from service_role;
revoke TRIGGER on table public.user_2fa_status from service_role;
revoke TRUNCATE on table public.user_2fa_status from service_role;
revoke UPDATE on table public.user_2fa_status from service_role;
revoke DELETE on table public.user_limit_overrides from authenticated;
revoke INSERT on table public.user_limit_overrides from authenticated;
revoke REFERENCES on table public.user_limit_overrides from authenticated;
revoke TRIGGER on table public.user_limit_overrides from authenticated;
revoke TRUNCATE on table public.user_limit_overrides from authenticated;
revoke UPDATE on table public.user_limit_overrides from authenticated;

-- ---- routine grants ------------------------------------------------------
grant EXECUTE on function public._assert_cash_register(p_tenant uuid, p_register uuid) to postgres;
grant EXECUTE on function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid) to postgres;
grant EXECUTE on function public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid) to postgres;
grant EXECUTE on function public.activity_logs_append_only() to postgres;
grant EXECUTE on function public.activity_logs_identifying_keys() to postgres;
grant EXECUTE on function public.activity_logs_redact() to postgres;
grant EXECUTE on function public.activity_logs_redact_row(p_row jsonb) to postgres;
grant EXECUTE on function public.activity_logs_retention_allowed() to postgres;
grant EXECUTE on function public.activity_logs_secret_keys() to postgres;
grant EXECUTE on function public.activity_logs_sensitive_keys() to postgres;
grant EXECUTE on function public.approve_expense_posted(p_expense_id uuid) to authenticated;
grant EXECUTE on function public.approve_expense_posted(p_expense_id uuid) to postgres;
grant EXECUTE on function public.audit_masked_keys() to postgres;
grant EXECUTE on function public.audit_redact_row(p_row jsonb) to postgres;
grant EXECUTE on function public.audit_sensitive_keys() to postgres;
grant EXECUTE on function public.audit_trail_append_only() to postgres;
grant EXECUTE on function public.audit_trail_redact() to postgres;
grant EXECUTE on function public.backfill_activity_logs_redaction() to postgres;
grant EXECUTE on function public.block_client_expense_status_change() to postgres;
grant EXECUTE on function public.create_payment_posted(p_payload jsonb) to authenticated;
grant EXECUTE on function public.create_payment_posted(p_payload jsonb) to postgres;
grant EXECUTE on function public.force_client_expense_pending() to postgres;
grant EXECUTE on function public.guard_payment_customer_matches_invoice() to postgres;
grant EXECUTE on function public.guard_payment_customer_matches_invoice() to service_role;
grant EXECUTE on function public.migration_log_append_only() to authenticated;
grant EXECUTE on function public.migration_log_append_only() to postgres;
grant EXECUTE on function public.migration_log_append_only() to service_role;
grant EXECUTE on function public.migration_log_stamp() to authenticated;
grant EXECUTE on function public.migration_log_stamp() to postgres;
grant EXECUTE on function public.migration_log_stamp() to service_role;
grant EXECUTE on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;
grant EXECUTE on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to postgres;
grant EXECUTE on function public.purge_old_audit_records() to nazra_retention;
grant EXECUTE on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to nazra_retention;
grant EXECUTE on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to postgres;
grant EXECUTE on function public.record_payment_posted(p_payment_id uuid) to authenticated;
grant EXECUTE on function public.record_payment_posted(p_payment_id uuid) to postgres;
grant EXECUTE on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;
grant EXECUTE on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to postgres;
grant EXECUTE on function public.settle_invoices_atomic(p_payload jsonb) to authenticated;
grant EXECUTE on function public.settle_invoices_atomic(p_payload jsonb) to postgres;
grant EXECUTE on function public.sync_payment_cash_movement() to postgres;
grant EXECUTE on function public.ulim_effective(_override numeric, _role numeric) to postgres;
grant EXECUTE on function public.ulim_guard_customer_credit_ceiling() to postgres;
grant EXECUTE on function public.ulim_guard_invoice_ceiling() to postgres;
grant EXECUTE on function public.ulim_is_service_call() to postgres;
grant EXECUTE on function public.ulim_state(_override numeric, _role numeric) to postgres;

revoke EXECUTE on function private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[], p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text) from authenticated;
revoke EXECUTE on function public._has_posted_journal(_source_type text, _source_id uuid) from authenticated;
revoke EXECUTE on function public._has_posted_journal(_source_type text, _source_id uuid) from postgres;
revoke EXECUTE on function public._has_posted_journal(_source_type text, _source_id uuid) from service_role;
revoke EXECUTE on function public._resolve_open_period(_tenant_id uuid, _date date) from postgres;
revoke EXECUTE on function public._resolve_open_period(_tenant_id uuid, _date date) from service_role;
revoke EXECUTE on function public.admin_requeue_event(_event_id uuid) from service_role;
revoke EXECUTE on function public.admin_set_user_active(_user_id uuid, _active boolean) from service_role;
revoke EXECUTE on function public.apply_dn_stock_on_post() from service_role;
revoke EXECUTE on function public.apply_gr_stock_on_post() from authenticated;
revoke EXECUTE on function public.apply_gr_stock_on_post() from service_role;
revoke EXECUTE on function public.auto_assign_default_tenant() from authenticated;
revoke EXECUTE on function public.auto_assign_default_tenant() from service_role;
revoke EXECUTE on function public.batch_validate_delete(p_ids uuid[]) from service_role;
revoke EXECUTE on function public.cancel_credit_note(p_credit_note_id uuid) from service_role;
revoke EXECUTE on function public.cancel_delivery_note(p_id uuid, _reason text) from service_role;
revoke EXECUTE on function public.cancel_goods_receipt(p_id uuid, _reason text) from service_role;
revoke EXECUTE on function public.check_rate_limit(_user_id uuid, _endpoint text) from authenticated;
revoke EXECUTE on function public.check_section_permission(_user_id uuid, _section text, _action text) from service_role;
revoke EXECUTE on function public.check_sod_violation(_user_id uuid, _section text, _action text, _entity_id uuid) from service_role;
revoke EXECUTE on function public.compute_permission_matrix(_user_id uuid) from service_role;
revoke EXECUTE on function public.compute_three_way_matching() from service_role;
revoke EXECUTE on function public.confirm_credit_note(p_credit_note_id uuid) from service_role;
revoke EXECUTE on function public.convert_invoice_to_delivery(p_invoice_id uuid, p_warehouse_id uuid) from service_role;
revoke EXECUTE on function public.convert_order_to_invoice(p_order_id uuid) from service_role;
revoke EXECUTE on function public.convert_quote_to_order(p_quote_id uuid) from service_role;
revoke EXECUTE on function public.count_users_with_sensitive_access() from service_role;
revoke EXECUTE on function public.effective_section_permission_full(_user_id uuid, _section text, _action text) from service_role;
revoke EXECUTE on function public.emit_customer_credit_exceeded() from service_role;
revoke EXECUTE on function public.emit_expense_approved() from service_role;
revoke EXECUTE on function public.emit_invoice_approved() from service_role;
revoke EXECUTE on function public.emit_payment_received() from service_role;
revoke EXECUTE on function public.emit_stock_depleted() from service_role;
revoke EXECUTE on function public.enforce_fiscal_period_open() from service_role;
revoke EXECUTE on function public.enforce_quote_totals_consistency() from service_role;
revoke EXECUTE on function public.ensure_credit_note_posting_accounts() from authenticated;
revoke EXECUTE on function public.ensure_credit_note_posting_accounts() from service_role;
revoke EXECUTE on function public.ensure_logistics_posting_accounts() from service_role;
revoke EXECUTE on function public.explicit_section_deny(_user_id uuid, _section text, _action text) from service_role;
revoke EXECUTE on function public.find_duplicate_customers(p_tenant_id uuid) from service_role;
revoke EXECUTE on function public.fn_log_pdf_profile_change() from service_role;
revoke EXECUTE on function public.fn_sync_pdf_asset_ref_count() from authenticated;
revoke EXECUTE on function public.fn_sync_pdf_asset_ref_count() from service_role;
revoke EXECUTE on function public.gen_quote_number() from service_role;
revoke EXECUTE on function public.generate_cash_transaction_number() from service_role;
revoke EXECUTE on function public.generate_credit_note_number() from service_role;
revoke EXECUTE on function public.generate_delivery_note_number() from service_role;
revoke EXECUTE on function public.generate_expense_number() from service_role;
revoke EXECUTE on function public.generate_goods_receipt_number() from service_role;
revoke EXECUTE on function public.generate_journal_number() from service_role;
revoke EXECUTE on function public.generate_payment_number() from service_role;
revoke EXECUTE on function public.generate_purchase_invoice_number() from service_role;
revoke EXECUTE on function public.get_all_tenants_admin() from service_role;
revoke EXECUTE on function public.get_approval_chain(_entity_type text, _amount numeric) from service_role;
revoke EXECUTE on function public.get_ar_aging_mv() from service_role;
revoke EXECUTE on function public.get_current_tenant() from service_role;
revoke EXECUTE on function public.get_customer_aging(_customer_id uuid) from service_role;
revoke EXECUTE on function public.get_customer_chart_data(_customer_id uuid) from service_role;
revoke EXECUTE on function public.get_customer_financial_summary(_customer_id uuid) from service_role;
revoke EXECUTE on function public.get_customer_health_score(_customer_id uuid) from service_role;
revoke EXECUTE on function public.get_customer_stats() from service_role;
revoke EXECUTE on function public.get_dashboard_overview() from service_role;
revoke EXECUTE on function public.get_inventory_valuation_mv() from service_role;
revoke EXECUTE on function public.get_invoice_item_returnable(_invoice_item_id uuid, _include_drafts boolean) from service_role;
revoke EXECUTE on function public.get_permission_matrix(_user_id uuid) from service_role;
revoke EXECUTE on function public.get_platform_role(_user_id uuid) from service_role;
revoke EXECUTE on function public.get_platform_stats() from service_role;
revoke EXECUTE on function public.get_sales_summary_mv() from service_role;
revoke EXECUTE on function public.get_sidebar_counts() from service_role;
revoke EXECUTE on function public.get_supplier_aging(_supplier_id uuid) from service_role;
revoke EXECUTE on function public.get_supplier_chart_data(_supplier_id uuid) from service_role;
revoke EXECUTE on function public.get_supplier_financial_summary(_supplier_id uuid) from service_role;
revoke EXECUTE on function public.get_supplier_health_score(_supplier_id uuid) from service_role;
revoke EXECUTE on function public.get_supplier_statement(_supplier_id uuid, _date_from date, _date_to date) from service_role;
revoke EXECUTE on function public.get_user_tenants(_user_id uuid) from service_role;
revoke EXECUTE on function public.guard_credit_note_items_immutable() from service_role;
revoke EXECUTE on function public.guard_profile_activation() from service_role;
revoke EXECUTE on function public.handle_new_user() from authenticated;
revoke EXECUTE on function public.handle_new_user() from service_role;
revoke EXECUTE on function public.has_any_role(_user_id uuid) from service_role;
revoke EXECUTE on function public.has_role(_user_id uuid, _role app_role) from service_role;
revoke EXECUTE on function public.invalidate_permission_cache() from authenticated;
revoke EXECUTE on function public.invalidate_permission_cache() from service_role;
revoke EXECUTE on function public.is_admin_equivalent_custom_role(_role_id uuid, _tenant_id uuid) from service_role;
revoke EXECUTE on function public.is_platform_admin(_user_id uuid) from service_role;
revoke EXECUTE on function public.is_tenant_member(_user_id uuid, _tenant_id uuid) from service_role;
revoke EXECUTE on function public.log_activity() from service_role;
revoke EXECUTE on function public.log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb) from service_role;
revoke EXECUTE on function public.log_slow_query(_endpoint text, _duration_ms numeric, _query_name text, _metadata jsonb) from service_role;
revoke EXECUTE on function public.merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid) from service_role;
revoke EXECUTE on function public.my_section_access() from service_role;
revoke EXECUTE on function public.needs_approval(_entity_type text, _amount numeric) from service_role;
revoke EXECUTE on function public.next_doc_number(_tenant_id uuid, _prefix text, _doc_year integer, _width integer) from authenticated;
revoke EXECUTE on function public.post_delivery_note(p_id uuid) from service_role;
revoke EXECUTE on function public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb) from authenticated;
revoke EXECUTE on function public.post_goods_receipt(p_id uuid) from service_role;
revoke EXECUTE on function public.post_purchase_invoice(p_id uuid) from service_role;
revoke EXECUTE on function public.prevent_approved_invoice_mutation() from service_role;
revoke EXECUTE on function public.prevent_posted_expense_mutation() from service_role;
revoke EXECUTE on function public.prevent_posted_journal_entry_mutation() from service_role;
revoke EXECUTE on function public.prevent_posted_journal_mutation() from service_role;
revoke EXECUTE on function public.prevent_posted_payment_mutation() from service_role;
revoke EXECUTE on function public.protect_journal_reversals_append_only() from service_role;
revoke EXECUTE on function public.protect_posted_dn() from service_role;
revoke EXECUTE on function public.protect_posted_gr() from service_role;
revoke EXECUTE on function public.protect_posted_pinv() from service_role;
revoke EXECUTE on function public.purge_old_audit_records() from service_role;
revoke EXECUTE on function public.recompute_register_balance(p_register_id uuid) from authenticated;
revoke EXECUTE on function public.reset_approval_on_invoice_edit() from authenticated;
revoke EXECUTE on function public.reset_approval_on_invoice_item_change() from authenticated;
revoke EXECUTE on function public.reverse_invoice_on_delete() from service_role;
revoke EXECUTE on function public.reverse_payment_on_delete() from service_role;
revoke EXECUTE on function public.save_role_field_permissions(_role_id uuid, _changes jsonb) from authenticated;
revoke EXECUTE on function public.save_role_field_permissions(_role_id uuid, _changes jsonb) from postgres;
revoke EXECUTE on function public.save_role_field_permissions(_role_id uuid, _changes jsonb) from service_role;
revoke EXECUTE on function public.save_role_section_permissions(_role_id uuid, _changes jsonb) from service_role;
revoke EXECUTE on function public.save_user_limits(_user_id uuid, _limits jsonb) from service_role;
revoke EXECUTE on function public.save_user_permissions(_user_id uuid, _changes jsonb) from service_role;
revoke EXECUTE on function public.set_dn_item_tenant() from service_role;
revoke EXECUTE on function public.set_gr_item_tenant() from service_role;
revoke EXECUTE on function public.set_pinv_item_tenant() from service_role;
revoke EXECUTE on function public.set_supplier_notes_tenant() from service_role;
revoke EXECUTE on function public.set_tenant_id_default() from service_role;
revoke EXECUTE on function public.set_user_active(_user_id uuid, _active boolean) from service_role;
revoke EXECUTE on function public.storage_tenant_from_path(_name text) from service_role;
revoke EXECUTE on function public.switch_user_tenant(_user_id uuid, _tenant_id uuid) from service_role;
revoke EXECUTE on function public.sync_credit_note_amount() from authenticated;
revoke EXECUTE on function public.sync_credit_note_amount() from service_role;
revoke EXECUTE on function public.toggle_tenant_status(_tenant_id uuid, _is_active boolean) from service_role;
revoke EXECUTE on function public.touch_tenant_appearance() from authenticated;
revoke EXECUTE on function public.touch_tenant_appearance() from postgres;
revoke EXECUTE on function public.touch_tenant_appearance() from service_role;
revoke EXECUTE on function public.track_changes() from service_role;
revoke EXECUTE on function public.update_customer_activity_on_payment() from service_role;
revoke EXECUTE on function public.update_customer_cached_stats() from service_role;
revoke EXECUTE on function public.update_customer_last_communication() from service_role;
revoke EXECUTE on function public.update_journal_totals() from service_role;
revoke EXECUTE on function public.update_tenant_subscription(_tenant_id uuid, _tier text) from service_role;
revoke EXECUTE on function public.update_updated_at_column() from service_role;
revoke EXECUTE on function public.user_permission_matrix(_user_id uuid) from service_role;
revoke EXECUTE on function public.validate_credit_note_before_confirm(p_credit_note_id uuid) from service_role;
revoke EXECUTE on function public.validate_credit_note_item() from service_role;
revoke EXECUTE on function public.validate_journal_balance() from service_role;
revoke EXECUTE on function public.validate_ledger_integrity(_tenant_id uuid) from service_role;

-- ---- default privileges --------------------------------------------------
-- Live still gives anon USAGE/SELECT on sequences; main revoked it in
-- 20261210400000_revoke_anon_on_public_sequences. main is stricter, so this
-- baseline follows main and leaves anon out of the sequences defaults row.
alter default privileges for role postgres in schema public revoke all on tables from public, anon;
alter default privileges for role postgres in schema public grant all on tables to authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on functions from public, anon;
alter default privileges for role postgres in schema public grant execute on functions to authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on sequences from public, anon;
alter default privileges for role postgres in schema public grant usage, select on sequences to authenticated, service_role;

commit;
