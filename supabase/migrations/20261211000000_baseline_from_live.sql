-- 20261211000000_baseline_from_live.sql
-- ===========================================================================
-- Baseline generated from the published database's catalog, not written by hand.
-- Source: read-only catalog queries (pg_proc, pg_trigger, pg_index, pg_constraint,
-- pg_class, pg_attribute, information_schema grants) taken 2026-12-11.
-- Generator: baseline/generate.py, snapshot digest d26c462e626a84bd
--
-- Closes the gaps a build from supabase/migrations alone leaves against live:
--   * 5 functions that exist only on live (create_journal_for_delivery_note,
--     create_journal_for_goods_receipt, is_period_closed, migration_log_stamp,
--     migration_log_append_only)
--   * 8 functions whose body differs from live
--   * 4 triggers (migration_log guard + stamp)
--   * 2 relations (migration_log + its sequence, _backfill_20261205_sales_role)
--   * 4 indexes, 7 constraints
--   * table, routine, sequence and default-privilege grants
--
-- NOT included on purpose (each is a decision, listed in the report):
--   * the paid_amount cluster  -> supabase/baseline-optional/paid_amount_from_live.sql
--   * tenant_id NOT NULL / DEFAULT relaxations (live is looser than the migrations)
--
-- Idempotent: safe to run twice. Wrapped in one transaction.
-- ===========================================================================
begin;


-- ---- sequences -----------------------------------------------------------
create sequence if not exists public.cash_txn_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.cash_txn_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.cash_txn_seq to authenticated;
grant select, usage on sequence public.cash_txn_seq to service_role;
grant select, usage on sequence public.cash_txn_seq to anon;
create sequence if not exists public.credit_note_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.credit_note_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.credit_note_seq to authenticated;
grant select, usage on sequence public.credit_note_seq to service_role;
grant select, usage on sequence public.credit_note_seq to anon;
create sequence if not exists public.delivery_note_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.delivery_note_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.delivery_note_seq to authenticated;
grant select, usage on sequence public.delivery_note_seq to service_role;
grant select, usage on sequence public.delivery_note_seq to anon;
create sequence if not exists public.expense_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.expense_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.expense_seq to authenticated;
grant select, usage on sequence public.expense_seq to service_role;
grant select, usage on sequence public.expense_seq to anon;
create sequence if not exists public.goods_receipt_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.goods_receipt_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.goods_receipt_seq to authenticated;
grant select, usage on sequence public.goods_receipt_seq to service_role;
grant select, usage on sequence public.goods_receipt_seq to anon;
create sequence if not exists public.journal_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.journal_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.journal_seq to authenticated;
grant select, usage on sequence public.journal_seq to service_role;
grant select, usage on sequence public.journal_seq to anon;
create sequence if not exists public.migration_log_id_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.migration_log_id_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.migration_log_id_seq to service_role;
create sequence if not exists public.payment_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.payment_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.payment_seq to authenticated;
grant select, usage on sequence public.payment_seq to service_role;
grant select, usage on sequence public.payment_seq to anon;
create sequence if not exists public.purchase_invoice_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1 cache 1 no cycle;
revoke all on sequence public.purchase_invoice_seq from public, anon, authenticated, service_role;
grant select, usage on sequence public.purchase_invoice_seq to authenticated;
grant select, usage on sequence public.purchase_invoice_seq to service_role;
grant select, usage on sequence public.purchase_invoice_seq to anon;

-- ---- tables that exist only on live --------------------------------------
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
create table if not exists public._backfill_20261205_sales_role (
  user_role_id uuid not null,
  tenant_id uuid,
  applied_at timestamp with time zone default now() not null
);
revoke all on table public._backfill_20261205_sales_role from public, anon, authenticated, service_role;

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
CREATE INDEX IF NOT EXISTS idx_invoices_warehouse ON public.invoices USING btree (warehouse_id);
CREATE UNIQUE INDEX IF NOT EXISTS migration_log_filename_sha_key ON public.migration_log USING btree (filename, file_sha256);
CREATE UNIQUE INDEX IF NOT EXISTS migration_log_pkey ON public.migration_log USING btree (id);
drop index if exists public.idx_dpl_failed;

-- ---- function definitions from live --------------------------------------
-- public.create_journal_for_delivery_note(_delivery_id uuid)  missing on repo build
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

-- public.create_journal_for_goods_receipt(_receipt_id uuid)  missing on repo build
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

-- public.is_period_closed(_tenant_id uuid, _date date)  missing on repo build
CREATE OR REPLACE FUNCTION public.is_period_closed(_tenant_id uuid, _date date)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _tenant_id
      AND _date BETWEEN start_date AND end_date
      AND (is_closed = true OR status <> 'open')
  )
$function$;
revoke all on function public.is_period_closed(_tenant_id uuid, _date date) from public, anon, authenticated, service_role;
grant execute on function public.is_period_closed(_tenant_id uuid, _date date) to authenticated;
grant execute on function public.is_period_closed(_tenant_id uuid, _date date) to service_role;

-- public.migration_log_append_only()  missing on repo build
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

-- public.migration_log_stamp()  missing on repo build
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

-- private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)  missing on repo build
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

-- public.ensure_credit_note_posting_accounts()  missing on repo build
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

-- public.ensure_logistics_posting_accounts()  missing on repo build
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

-- public.generate_cash_transaction_number()  missing on repo build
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

-- public.generate_expense_number()  missing on repo build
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

-- public.is_tenant_member(_user_id uuid, _tenant_id uuid)  missing on repo build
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

-- public.post_delivery_note(p_id uuid)  missing on repo build
CREATE OR REPLACE FUNCTION public.post_delivery_note(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _warnings int;
  _journal_res jsonb;
BEGIN
  PERFORM set_config('app.writer', 'post_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status NOT IN ('draft','in_transit') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.delivery_note_items WHERE delivery_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.delivery_notes
    SET status = 'delivered', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_delivery_note(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE table_name = 'delivery_notes' AND operation = 'stock_warning' AND record_id = p_id
    AND created_at > now() - interval '5 seconds';

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number,
          (_journal_res->>'journal_id')::uuid,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'success' END,
          _journal_res->>'reason',
          (_journal_res->>'total_cost')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count,
                            'stock_warnings', _warnings, 'journal', _journal_res);
END $function$;
revoke all on function public.post_delivery_note(p_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.post_delivery_note(p_id uuid) to authenticated;

-- public.post_goods_receipt(p_id uuid)  missing on repo build
CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _journal_res jsonb;
  _journal_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN RETURN jsonb_build_object('success', false, 'error', 'no_items'); END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.goods_receipts
    SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_goods_receipt(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  _journal_id := (_journal_res->>'journal_id')::uuid;

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, _journal_id,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'success' END,
          _journal_res->>'reason',
          (_journal_res->>'total')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id,
    'items_processed', _items_count, 'journal', _journal_res);
END $function$;
revoke all on function public.post_goods_receipt(p_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.post_goods_receipt(p_id uuid) to authenticated;


-- ---- triggers that exist only on live ------------------------------------
drop trigger if exists migration_log_no_delete on public.migration_log;
CREATE TRIGGER migration_log_no_delete BEFORE DELETE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_no_truncate on public.migration_log;
CREATE TRIGGER migration_log_no_truncate BEFORE TRUNCATE ON public.migration_log FOR EACH STATEMENT EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_no_update on public.migration_log;
CREATE TRIGGER migration_log_no_update BEFORE UPDATE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();
drop trigger if exists migration_log_stamp on public.migration_log;
CREATE TRIGGER migration_log_stamp BEFORE INSERT ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_stamp();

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
grant REFERENCES on table public.activity_logs to authenticated;
grant TRIGGER on table public.activity_logs to authenticated;
grant TRUNCATE on table public.activity_logs to authenticated;
grant REFERENCES on table public.approval_chains to authenticated;
grant TRIGGER on table public.approval_chains to authenticated;
grant TRUNCATE on table public.approval_chains to authenticated;
grant REFERENCES on table public.approval_records to authenticated;
grant TRIGGER on table public.approval_records to authenticated;
grant TRUNCATE on table public.approval_records to authenticated;
grant REFERENCES on table public.attachments to authenticated;
grant TRIGGER on table public.attachments to authenticated;
grant TRUNCATE on table public.attachments to authenticated;
grant REFERENCES on table public.attendance_records to authenticated;
grant TRIGGER on table public.attendance_records to authenticated;
grant TRUNCATE on table public.attendance_records to authenticated;
grant REFERENCES on table public.bank_accounts to authenticated;
grant TRIGGER on table public.bank_accounts to authenticated;
grant TRUNCATE on table public.bank_accounts to authenticated;
grant REFERENCES on table public.cash_registers to authenticated;
grant TRIGGER on table public.cash_registers to authenticated;
grant TRUNCATE on table public.cash_registers to authenticated;
grant REFERENCES on table public.cash_transactions to authenticated;
grant TRIGGER on table public.cash_transactions to authenticated;
grant TRUNCATE on table public.cash_transactions to authenticated;
grant REFERENCES on table public.chart_of_accounts to authenticated;
grant TRIGGER on table public.chart_of_accounts to authenticated;
grant TRUNCATE on table public.chart_of_accounts to authenticated;
grant REFERENCES on table public.company_settings to authenticated;
grant TRIGGER on table public.company_settings to authenticated;
grant TRUNCATE on table public.company_settings to authenticated;
grant REFERENCES on table public.credit_note_items to authenticated;
grant TRIGGER on table public.credit_note_items to authenticated;
grant TRUNCATE on table public.credit_note_items to authenticated;
grant REFERENCES on table public.credit_notes to authenticated;
grant TRIGGER on table public.credit_notes to authenticated;
grant TRUNCATE on table public.credit_notes to authenticated;
grant REFERENCES on table public.custom_roles to authenticated;
grant TRIGGER on table public.custom_roles to authenticated;
grant TRUNCATE on table public.custom_roles to authenticated;
grant REFERENCES on table public.customer_addresses to authenticated;
grant TRIGGER on table public.customer_addresses to authenticated;
grant TRUNCATE on table public.customer_addresses to authenticated;
grant REFERENCES on table public.customer_categories to authenticated;
grant TRIGGER on table public.customer_categories to authenticated;
grant TRUNCATE on table public.customer_categories to authenticated;
grant REFERENCES on table public.customer_communications to authenticated;
grant TRIGGER on table public.customer_communications to authenticated;
grant TRUNCATE on table public.customer_communications to authenticated;
grant REFERENCES on table public.customer_notes to authenticated;
grant TRIGGER on table public.customer_notes to authenticated;
grant TRUNCATE on table public.customer_notes to authenticated;
grant REFERENCES on table public.customer_reminders to authenticated;
grant TRIGGER on table public.customer_reminders to authenticated;
grant TRUNCATE on table public.customer_reminders to authenticated;
grant REFERENCES on table public.customers to authenticated;
grant TRIGGER on table public.customers to authenticated;
grant TRUNCATE on table public.customers to authenticated;
grant REFERENCES on table public.customers_safe to anon;
grant TRIGGER on table public.customers_safe to anon;
grant TRUNCATE on table public.customers_safe to anon;
grant REFERENCES on table public.customers_safe to authenticated;
grant TRIGGER on table public.customers_safe to authenticated;
grant TRUNCATE on table public.customers_safe to authenticated;
grant REFERENCES on table public.customers_safe to service_role;
grant TRIGGER on table public.customers_safe to service_role;
grant TRUNCATE on table public.customers_safe to service_role;
grant REFERENCES on table public.delivery_note_items to authenticated;
grant TRIGGER on table public.delivery_note_items to authenticated;
grant TRUNCATE on table public.delivery_note_items to authenticated;
grant REFERENCES on table public.delivery_notes to authenticated;
grant TRIGGER on table public.delivery_notes to authenticated;
grant TRUNCATE on table public.delivery_notes to authenticated;
grant REFERENCES on table public.dispatcher_batch_runs to authenticated;
grant TRIGGER on table public.dispatcher_batch_runs to authenticated;
grant TRUNCATE on table public.dispatcher_batch_runs to authenticated;
grant REFERENCES on table public.dispatcher_event_executions to authenticated;
grant TRIGGER on table public.dispatcher_event_executions to authenticated;
grant TRUNCATE on table public.dispatcher_event_executions to authenticated;
grant REFERENCES on table public.document_posting_log to authenticated;
grant TRIGGER on table public.document_posting_log to authenticated;
grant TRUNCATE on table public.document_posting_log to authenticated;
grant REFERENCES on table public.domain_events to authenticated;
grant TRIGGER on table public.domain_events to authenticated;
grant TRUNCATE on table public.domain_events to authenticated;
grant REFERENCES on table public.employees to authenticated;
grant TRIGGER on table public.employees to authenticated;
grant TRUNCATE on table public.employees to authenticated;
grant REFERENCES on table public.employees_safe to anon;
grant TRIGGER on table public.employees_safe to anon;
grant TRUNCATE on table public.employees_safe to anon;
grant REFERENCES on table public.employees_safe to authenticated;
grant TRIGGER on table public.employees_safe to authenticated;
grant TRUNCATE on table public.employees_safe to authenticated;
grant REFERENCES on table public.employees_safe to service_role;
grant TRIGGER on table public.employees_safe to service_role;
grant TRUNCATE on table public.employees_safe to service_role;
grant REFERENCES on table public.event_dispatcher_backlog to anon;
grant TRIGGER on table public.event_dispatcher_backlog to anon;
grant TRUNCATE on table public.event_dispatcher_backlog to anon;
grant REFERENCES on table public.event_dispatcher_backlog to authenticated;
grant TRIGGER on table public.event_dispatcher_backlog to authenticated;
grant TRUNCATE on table public.event_dispatcher_backlog to authenticated;
grant REFERENCES on table public.event_dispatcher_backlog to service_role;
grant TRIGGER on table public.event_dispatcher_backlog to service_role;
grant TRUNCATE on table public.event_dispatcher_backlog to service_role;
grant REFERENCES on table public.event_dispatcher_metrics to anon;
grant TRIGGER on table public.event_dispatcher_metrics to anon;
grant TRUNCATE on table public.event_dispatcher_metrics to anon;
grant REFERENCES on table public.event_dispatcher_metrics to authenticated;
grant TRIGGER on table public.event_dispatcher_metrics to authenticated;
grant TRUNCATE on table public.event_dispatcher_metrics to authenticated;
grant REFERENCES on table public.event_dispatcher_metrics to service_role;
grant TRIGGER on table public.event_dispatcher_metrics to service_role;
grant TRUNCATE on table public.event_dispatcher_metrics to service_role;
grant REFERENCES on table public.event_metrics to authenticated;
grant TRIGGER on table public.event_metrics to authenticated;
grant TRUNCATE on table public.event_metrics to authenticated;
grant REFERENCES on table public.expense_categories to authenticated;
grant TRIGGER on table public.expense_categories to authenticated;
grant TRUNCATE on table public.expense_categories to authenticated;
grant REFERENCES on table public.expenses to authenticated;
grant TRIGGER on table public.expenses to authenticated;
grant TRUNCATE on table public.expenses to authenticated;
grant REFERENCES on table public.export_templates to authenticated;
grant TRIGGER on table public.export_templates to authenticated;
grant TRUNCATE on table public.export_templates to authenticated;
grant REFERENCES on table public.fiscal_periods to authenticated;
grant TRIGGER on table public.fiscal_periods to authenticated;
grant TRUNCATE on table public.fiscal_periods to authenticated;
grant REFERENCES on table public.goods_receipt_items to authenticated;
grant TRIGGER on table public.goods_receipt_items to authenticated;
grant TRUNCATE on table public.goods_receipt_items to authenticated;
grant REFERENCES on table public.goods_receipts to authenticated;
grant TRIGGER on table public.goods_receipts to authenticated;
grant TRUNCATE on table public.goods_receipts to authenticated;
grant REFERENCES on table public.invoice_events to authenticated;
grant TRIGGER on table public.invoice_events to authenticated;
grant TRUNCATE on table public.invoice_events to authenticated;
grant REFERENCES on table public.invoice_item_returns_summary to anon;
grant TRIGGER on table public.invoice_item_returns_summary to anon;
grant TRUNCATE on table public.invoice_item_returns_summary to anon;
grant REFERENCES on table public.invoice_item_returns_summary to authenticated;
grant SELECT on table public.invoice_item_returns_summary to authenticated;
grant TRIGGER on table public.invoice_item_returns_summary to authenticated;
grant TRUNCATE on table public.invoice_item_returns_summary to authenticated;
grant REFERENCES on table public.invoice_item_returns_summary to service_role;
grant TRIGGER on table public.invoice_item_returns_summary to service_role;
grant TRUNCATE on table public.invoice_item_returns_summary to service_role;
grant REFERENCES on table public.invoice_items to authenticated;
grant TRIGGER on table public.invoice_items to authenticated;
grant TRUNCATE on table public.invoice_items to authenticated;
grant REFERENCES on table public.invoices to authenticated;
grant TRIGGER on table public.invoices to authenticated;
grant TRUNCATE on table public.invoices to authenticated;
grant REFERENCES on table public.journal_entries to authenticated;
grant TRIGGER on table public.journal_entries to authenticated;
grant TRUNCATE on table public.journal_entries to authenticated;
grant REFERENCES on table public.journal_reversals to authenticated;
grant TRIGGER on table public.journal_reversals to authenticated;
grant TRUNCATE on table public.journal_reversals to authenticated;
grant REFERENCES on table public.journals to authenticated;
grant TRIGGER on table public.journals to authenticated;
grant TRUNCATE on table public.journals to authenticated;
grant REFERENCES on table public.leave_requests to authenticated;
grant TRIGGER on table public.leave_requests to authenticated;
grant TRUNCATE on table public.leave_requests to authenticated;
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
grant REFERENCES on table public.notifications to authenticated;
grant TRIGGER on table public.notifications to authenticated;
grant TRUNCATE on table public.notifications to authenticated;
grant REFERENCES on table public.operation_idempotency to authenticated;
grant TRIGGER on table public.operation_idempotency to authenticated;
grant TRUNCATE on table public.operation_idempotency to authenticated;
grant REFERENCES on table public.payments to authenticated;
grant TRIGGER on table public.payments to authenticated;
grant TRUNCATE on table public.payments to authenticated;
grant REFERENCES on table public.pdf_export_jobs to authenticated;
grant TRIGGER on table public.pdf_export_jobs to authenticated;
grant TRUNCATE on table public.pdf_export_jobs to authenticated;
grant REFERENCES on table public.permission_matrix_cache to authenticated;
grant TRIGGER on table public.permission_matrix_cache to authenticated;
grant TRUNCATE on table public.permission_matrix_cache to authenticated;
grant REFERENCES on table public.platform_admins to authenticated;
grant TRIGGER on table public.platform_admins to authenticated;
grant TRUNCATE on table public.platform_admins to authenticated;
grant REFERENCES on table public.platform_audit_logs to authenticated;
grant TRIGGER on table public.platform_audit_logs to authenticated;
grant TRUNCATE on table public.platform_audit_logs to authenticated;
grant REFERENCES on table public.posting_account_map to authenticated;
grant TRIGGER on table public.posting_account_map to authenticated;
grant TRUNCATE on table public.posting_account_map to authenticated;
grant REFERENCES on table public.price_list_items to authenticated;
grant TRIGGER on table public.price_list_items to authenticated;
grant TRUNCATE on table public.price_list_items to authenticated;
grant REFERENCES on table public.price_lists to authenticated;
grant TRIGGER on table public.price_lists to authenticated;
grant TRUNCATE on table public.price_lists to authenticated;
grant REFERENCES on table public.product_categories to authenticated;
grant TRIGGER on table public.product_categories to authenticated;
grant TRUNCATE on table public.product_categories to authenticated;
grant REFERENCES on table public.product_stock to authenticated;
grant TRIGGER on table public.product_stock to authenticated;
grant TRUNCATE on table public.product_stock to authenticated;
grant REFERENCES on table public.product_variants to authenticated;
grant TRIGGER on table public.product_variants to authenticated;
grant TRUNCATE on table public.product_variants to authenticated;
grant REFERENCES on table public.products to authenticated;
grant TRIGGER on table public.products to authenticated;
grant TRUNCATE on table public.products to authenticated;
grant REFERENCES on table public.profiles to authenticated;
grant TRIGGER on table public.profiles to authenticated;
grant TRUNCATE on table public.profiles to authenticated;
grant REFERENCES on table public.purchase_invoice_items to authenticated;
grant TRIGGER on table public.purchase_invoice_items to authenticated;
grant TRUNCATE on table public.purchase_invoice_items to authenticated;
grant REFERENCES on table public.purchase_invoices to authenticated;
grant TRIGGER on table public.purchase_invoices to authenticated;
grant TRUNCATE on table public.purchase_invoices to authenticated;
grant REFERENCES on table public.purchase_order_items to authenticated;
grant TRIGGER on table public.purchase_order_items to authenticated;
grant TRUNCATE on table public.purchase_order_items to authenticated;
grant REFERENCES on table public.purchase_orders to authenticated;
grant TRIGGER on table public.purchase_orders to authenticated;
grant TRUNCATE on table public.purchase_orders to authenticated;
grant REFERENCES on table public.push_subscriptions to authenticated;
grant TRIGGER on table public.push_subscriptions to authenticated;
grant TRUNCATE on table public.push_subscriptions to authenticated;
grant REFERENCES on table public.quotation_items to authenticated;
grant TRIGGER on table public.quotation_items to authenticated;
grant TRUNCATE on table public.quotation_items to authenticated;
grant REFERENCES on table public.quotations to authenticated;
grant TRIGGER on table public.quotations to authenticated;
grant TRUNCATE on table public.quotations to authenticated;
grant REFERENCES on table public.quote_items to authenticated;
grant TRIGGER on table public.quote_items to authenticated;
grant TRUNCATE on table public.quote_items to authenticated;
grant REFERENCES on table public.quotes to authenticated;
grant TRIGGER on table public.quotes to authenticated;
grant TRUNCATE on table public.quotes to authenticated;
grant REFERENCES on table public.rate_limit_config to authenticated;
grant TRIGGER on table public.rate_limit_config to authenticated;
grant TRUNCATE on table public.rate_limit_config to authenticated;
grant REFERENCES on table public.rate_limits to authenticated;
grant TRIGGER on table public.rate_limits to authenticated;
grant TRUNCATE on table public.rate_limits to authenticated;
grant REFERENCES on table public.report_templates to authenticated;
grant TRIGGER on table public.report_templates to authenticated;
grant TRUNCATE on table public.report_templates to authenticated;
grant REFERENCES on table public.restore_snapshots to authenticated;
grant TRIGGER on table public.restore_snapshots to authenticated;
grant TRUNCATE on table public.restore_snapshots to authenticated;
grant REFERENCES on table public.role_field_permissions to authenticated;
grant TRIGGER on table public.role_field_permissions to authenticated;
grant TRUNCATE on table public.role_field_permissions to authenticated;
grant REFERENCES on table public.role_limits to authenticated;
grant TRIGGER on table public.role_limits to authenticated;
grant TRUNCATE on table public.role_limits to authenticated;
grant REFERENCES on table public.role_section_baseline to authenticated;
grant TRIGGER on table public.role_section_baseline to authenticated;
grant TRUNCATE on table public.role_section_baseline to authenticated;
grant REFERENCES on table public.role_section_permissions to authenticated;
grant TRIGGER on table public.role_section_permissions to authenticated;
grant TRUNCATE on table public.role_section_permissions to authenticated;
grant REFERENCES on table public.sales_order_items to authenticated;
grant TRIGGER on table public.sales_order_items to authenticated;
grant TRUNCATE on table public.sales_order_items to authenticated;
grant REFERENCES on table public.sales_orders to authenticated;
grant TRIGGER on table public.sales_orders to authenticated;
grant TRUNCATE on table public.sales_orders to authenticated;
grant REFERENCES on table public.section_customizations to authenticated;
grant TRIGGER on table public.section_customizations to authenticated;
grant TRUNCATE on table public.section_customizations to authenticated;
grant REFERENCES on table public.security_dashboard to anon;
grant TRIGGER on table public.security_dashboard to anon;
grant TRUNCATE on table public.security_dashboard to anon;
grant REFERENCES on table public.security_dashboard to authenticated;
grant TRIGGER on table public.security_dashboard to authenticated;
grant TRUNCATE on table public.security_dashboard to authenticated;
grant REFERENCES on table public.security_dashboard to service_role;
grant TRIGGER on table public.security_dashboard to service_role;
grant TRUNCATE on table public.security_dashboard to service_role;
grant REFERENCES on table public.slow_queries_log to authenticated;
grant TRIGGER on table public.slow_queries_log to authenticated;
grant TRUNCATE on table public.slow_queries_log to authenticated;
grant REFERENCES on table public.sod_rules to authenticated;
grant TRIGGER on table public.sod_rules to authenticated;
grant TRUNCATE on table public.sod_rules to authenticated;
grant REFERENCES on table public.stock_movements to authenticated;
grant TRIGGER on table public.stock_movements to authenticated;
grant TRUNCATE on table public.stock_movements to authenticated;
grant REFERENCES on table public.supplier_notes to authenticated;
grant TRIGGER on table public.supplier_notes to authenticated;
grant TRUNCATE on table public.supplier_notes to authenticated;
grant REFERENCES on table public.supplier_payments to authenticated;
grant TRIGGER on table public.supplier_payments to authenticated;
grant TRUNCATE on table public.supplier_payments to authenticated;
grant REFERENCES on table public.suppliers to authenticated;
grant TRIGGER on table public.suppliers to authenticated;
grant TRUNCATE on table public.suppliers to authenticated;
grant REFERENCES on table public.suppliers_safe to anon;
grant TRIGGER on table public.suppliers_safe to anon;
grant TRUNCATE on table public.suppliers_safe to anon;
grant REFERENCES on table public.suppliers_safe to authenticated;
grant TRIGGER on table public.suppliers_safe to authenticated;
grant TRUNCATE on table public.suppliers_safe to authenticated;
grant REFERENCES on table public.suppliers_safe to service_role;
grant TRIGGER on table public.suppliers_safe to service_role;
grant TRUNCATE on table public.suppliers_safe to service_role;
grant REFERENCES on table public.suspicious_activities to anon;
grant TRIGGER on table public.suspicious_activities to anon;
grant TRUNCATE on table public.suspicious_activities to anon;
grant REFERENCES on table public.suspicious_activities to authenticated;
grant TRIGGER on table public.suspicious_activities to authenticated;
grant TRUNCATE on table public.suspicious_activities to authenticated;
grant REFERENCES on table public.suspicious_activities to service_role;
grant TRIGGER on table public.suspicious_activities to service_role;
grant TRUNCATE on table public.suspicious_activities to service_role;
grant REFERENCES on table public.sync_logs to authenticated;
grant TRIGGER on table public.sync_logs to authenticated;
grant TRUNCATE on table public.sync_logs to authenticated;
grant REFERENCES on table public.system_settings to authenticated;
grant TRIGGER on table public.system_settings to authenticated;
grant TRUNCATE on table public.system_settings to authenticated;
grant REFERENCES on table public.tasks to authenticated;
grant TRIGGER on table public.tasks to authenticated;
grant TRUNCATE on table public.tasks to authenticated;
grant REFERENCES on table public.tenant_cost_centers to authenticated;
grant TRIGGER on table public.tenant_cost_centers to authenticated;
grant TRUNCATE on table public.tenant_cost_centers to authenticated;
grant REFERENCES on table public.tenant_departments to authenticated;
grant TRIGGER on table public.tenant_departments to authenticated;
grant TRUNCATE on table public.tenant_departments to authenticated;
grant REFERENCES on table public.tenant_pdf_assets to authenticated;
grant TRIGGER on table public.tenant_pdf_assets to authenticated;
grant TRUNCATE on table public.tenant_pdf_assets to authenticated;
grant REFERENCES on table public.tenant_pdf_profile_audit to authenticated;
grant TRIGGER on table public.tenant_pdf_profile_audit to authenticated;
grant TRUNCATE on table public.tenant_pdf_profile_audit to authenticated;
grant REFERENCES on table public.tenant_pdf_profiles to authenticated;
grant TRIGGER on table public.tenant_pdf_profiles to authenticated;
grant TRUNCATE on table public.tenant_pdf_profiles to authenticated;
grant REFERENCES on table public.tenant_projects to authenticated;
grant TRIGGER on table public.tenant_projects to authenticated;
grant TRUNCATE on table public.tenant_projects to authenticated;
grant REFERENCES on table public.tenants to authenticated;
grant TRIGGER on table public.tenants to authenticated;
grant TRUNCATE on table public.tenants to authenticated;
grant REFERENCES on table public.user_2fa_settings to authenticated;
grant TRIGGER on table public.user_2fa_settings to authenticated;
grant TRUNCATE on table public.user_2fa_settings to authenticated;
grant REFERENCES on table public.user_2fa_status to anon;
grant TRIGGER on table public.user_2fa_status to anon;
grant TRUNCATE on table public.user_2fa_status to anon;
grant REFERENCES on table public.user_2fa_status to authenticated;
grant TRIGGER on table public.user_2fa_status to authenticated;
grant TRUNCATE on table public.user_2fa_status to authenticated;
grant REFERENCES on table public.user_2fa_status to service_role;
grant TRIGGER on table public.user_2fa_status to service_role;
grant TRUNCATE on table public.user_2fa_status to service_role;
grant REFERENCES on table public.user_dashboard_settings to authenticated;
grant TRIGGER on table public.user_dashboard_settings to authenticated;
grant TRUNCATE on table public.user_dashboard_settings to authenticated;
grant REFERENCES on table public.user_limit_overrides to authenticated;
grant TRIGGER on table public.user_limit_overrides to authenticated;
grant REFERENCES on table public.user_login_history to authenticated;
grant TRIGGER on table public.user_login_history to authenticated;
grant TRUNCATE on table public.user_login_history to authenticated;
grant REFERENCES on table public.user_notification_settings to authenticated;
grant TRIGGER on table public.user_notification_settings to authenticated;
grant TRUNCATE on table public.user_notification_settings to authenticated;
grant REFERENCES on table public.user_offline_settings to authenticated;
grant TRIGGER on table public.user_offline_settings to authenticated;
grant TRUNCATE on table public.user_offline_settings to authenticated;
grant REFERENCES on table public.user_preferences to authenticated;
grant TRIGGER on table public.user_preferences to authenticated;
grant TRUNCATE on table public.user_preferences to authenticated;
grant REFERENCES on table public.user_roles to authenticated;
grant TRIGGER on table public.user_roles to authenticated;
grant TRUNCATE on table public.user_roles to authenticated;
grant REFERENCES on table public.user_saved_views to authenticated;
grant TRIGGER on table public.user_saved_views to authenticated;
grant TRUNCATE on table public.user_saved_views to authenticated;
grant REFERENCES on table public.user_sidebar_settings to authenticated;
grant TRIGGER on table public.user_sidebar_settings to authenticated;
grant TRUNCATE on table public.user_sidebar_settings to authenticated;
grant REFERENCES on table public.user_tenants to authenticated;
grant TRIGGER on table public.user_tenants to authenticated;
grant TRUNCATE on table public.user_tenants to authenticated;
grant REFERENCES on table public.warehouses to authenticated;
grant TRIGGER on table public.warehouses to authenticated;
grant TRUNCATE on table public.warehouses to authenticated;

-- grants the migrations add that live does not have
revoke DELETE on table public.audit_trail from authenticated;
revoke INSERT on table public.audit_trail from authenticated;
revoke UPDATE on table public.audit_trail from authenticated;

-- ---- routine grants ------------------------------------------------------
grant EXECUTE on function public.create_journal_for_delivery_note(_delivery_id uuid) to postgres;
grant EXECUTE on function public.create_journal_for_delivery_note(_delivery_id uuid) to service_role;
grant EXECUTE on function public.create_journal_for_goods_receipt(_receipt_id uuid) to postgres;
grant EXECUTE on function public.create_journal_for_goods_receipt(_receipt_id uuid) to service_role;
grant EXECUTE on function public.is_period_closed(_tenant_id uuid, _date date) to authenticated;
grant EXECUTE on function public.is_period_closed(_tenant_id uuid, _date date) to postgres;
grant EXECUTE on function public.is_period_closed(_tenant_id uuid, _date date) to service_role;
grant EXECUTE on function public.migration_log_append_only() to authenticated;
grant EXECUTE on function public.migration_log_append_only() to postgres;
grant EXECUTE on function public.migration_log_append_only() to service_role;
grant EXECUTE on function public.migration_log_stamp() to authenticated;
grant EXECUTE on function public.migration_log_stamp() to postgres;
grant EXECUTE on function public.migration_log_stamp() to service_role;

revoke EXECUTE on function private.state_log_write(p_tbl text, p_op text, p_row uuid, p_tenant uuid, p_changed text[], p_old jsonb, p_new jsonb, p_uid uuid, p_user text, p_jwt text, p_writer text, p_locked boolean, p_verdict text) from authenticated;
revoke EXECUTE on function public.apply_gr_stock_on_post() from authenticated;
revoke EXECUTE on function public.auto_assign_default_tenant() from authenticated;
revoke EXECUTE on function public.fn_sync_pdf_asset_ref_count() from authenticated;
revoke EXECUTE on function public.guard_payment_customer_matches_invoice() from authenticated;
revoke EXECUTE on function public.handle_new_user() from authenticated;
revoke EXECUTE on function public.invalidate_permission_cache() from authenticated;
revoke EXECUTE on function public.provision_install_tenant(p_admin_email text, p_admin_password text, p_admin_full_name text, p_fiscal_year integer) from postgres;
revoke EXECUTE on function public.provision_tenant(p_company_name text, p_admin_email text, p_admin_password text, p_admin_full_name text, p_fiscal_year integer, p_tenant_id uuid) from postgres;
revoke EXECUTE on function public.sync_credit_note_amount() from authenticated;
revoke EXECUTE on function public.verify_tenant_books(p_tenant uuid) from authenticated;
revoke EXECUTE on function public.verify_tenant_books(p_tenant uuid) from postgres;
revoke EXECUTE on function public.verify_tenant_books(p_tenant uuid) from service_role;

-- ---- default privileges, as measured on live -----------------------------
alter default privileges for role postgres in schema public revoke all on tables from public, anon;
alter default privileges for role postgres in schema public grant all on tables to authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on functions from public, anon;
alter default privileges for role postgres in schema public grant execute on functions to authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on sequences from public, anon;
alter default privileges for role postgres in schema public grant usage, select on sequences to anon, authenticated, service_role;

commit;
