-- Minimal Supabase-shaped fixture: only what the objects under test touch.
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;

CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;

CREATE TYPE public.app_role AS ENUM ('admin','accountant','sales','warehouse','viewer');

CREATE TABLE public.tenants (
  slug text NOT NULL DEFAULT 'x',
  domain text NOT NULL DEFAULT 'x.example',id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text);
CREATE TABLE public.user_tenants (
  user_id uuid NOT NULL, tenant_id uuid NOT NULL REFERENCES public.tenants(id),
  is_default boolean NOT NULL DEFAULT false, joined_at timestamptz DEFAULT now(),
  PRIMARY KEY (user_id, tenant_id));
CREATE TABLE public.user_roles (
  user_id uuid NOT NULL, role public.app_role NOT NULL,
  tenant_id uuid NOT NULL REFERENCES public.tenants(id),
  PRIMARY KEY (user_id, role, tenant_id));

CREATE OR REPLACE FUNCTION public.get_current_tenant() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT ut.tenant_id FROM public.user_tenants ut
   WHERE ut.user_id = auth.uid() AND ut.is_default = true LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = public.get_current_tenant()
  );
$$;

-- The permission chain, verbatim from the migrations: check_permission_item is the gate every
-- RLS policy and every permission check calls, so a harness that answers a different question
-- measures nothing. It reads effective_permission_item, which reads these three tables.
CREATE TABLE IF NOT EXISTS public.permission_catalog (
  key text PRIMARY KEY,
  section text,
  label_ar text,
  label_en text);

CREATE TABLE IF NOT EXISTS public.role_permission_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  role_id uuid NOT NULL REFERENCES public.custom_roles(id),
  item_key text NOT NULL REFERENCES public.permission_catalog(key),
  allowed boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (role_id, item_key));

CREATE TABLE IF NOT EXISTS public.user_permission_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  user_id uuid NOT NULL,
  item_key text NOT NULL REFERENCES public.permission_catalog(key),
  allowed boolean NOT NULL,
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, user_id, item_key));

CREATE OR REPLACE FUNCTION public.effective_permission_item(_user_id uuid, _item_key text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_user_allowed boolean;
  v_role uuid;
  v_role_allowed boolean;
begin
  -- an admin can never be blocked, whatever overrides exist
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select allowed into v_user_allowed
    from public.user_permission_items
   where user_id = _user_id and item_key = _item_key and tenant_id = v_tenant
   limit 1;

  if v_user_allowed is not null then
    return v_user_allowed;
  end if;

  select custom_role_id into v_role
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  select allowed into v_role_allowed
    from public.role_permission_items
   where role_id = v_role and item_key = _item_key
   limit 1;

  return coalesce(v_role_allowed, false);
end
$function$
;

CREATE OR REPLACE FUNCTION public.check_permission_item(_item_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select public.effective_permission_item(auth.uid(), _item_key);
$function$
;

CREATE OR REPLACE FUNCTION private.has_posted_journal(_type text, _id uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT false $$;

CREATE TABLE public.cash_registers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid,
  name text, opening_balance numeric DEFAULT 0, current_balance numeric DEFAULT 0);

CREATE TABLE public.cash_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid,
  register_id uuid REFERENCES public.cash_registers(id),
  transaction_type text NOT NULL, amount numeric NOT NULL CHECK (amount > 0),
  balance_after numeric, reference_type text, reference_id uuid,
  description text, created_by uuid, transaction_number text,
  created_at timestamptz DEFAULT now());

CREATE TABLE public.expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  expense_number text NOT NULL UNIQUE,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_method text NOT NULL CHECK (payment_method IN ('cash','bank','card')),
  register_id uuid REFERENCES public.cash_registers(id),
  expense_date date NOT NULL DEFAULT CURRENT_DATE,
  description text, receipt_url text, supplier_id uuid, category_id uuid,
  approved_by uuid,
  status text DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  rejection_reason text, created_by uuid,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());

CREATE TABLE public.activity_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL, action text NOT NULL,
  entity_type text NOT NULL, entity_id text, entity_name text,
  old_values jsonb, new_values jsonb, ip_address text,
  created_at timestamptz DEFAULT now() NOT NULL, tenant_id uuid, correlation_id uuid);

CREATE TABLE public.audit_trail (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, user_id uuid,
  table_name text, record_id uuid, operation text, before_value jsonb,
  after_value jsonb, changed_fields text[], ip_address text, user_agent text,
  created_at timestamptz NOT NULL DEFAULT now());

-- The two audit triggers exactly as the repo has them, before this change.

-- stub for the repair path (the real one lives in the repo's posting migrations)
CREATE OR REPLACE FUNCTION public.post_document_atomic(_event text, _source_type text, _source_id uuid, _payload jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_id uuid;
BEGIN
  INSERT INTO public.journals(tenant_id, journal_number, source_type, source_id, total_amount)
  VALUES ((_payload->>'tenant_id')::uuid, 'J-'||substr(gen_random_uuid()::text,1,8), _source_type, _source_id, 0)
  RETURNING id INTO v_id;
  RETURN v_id;
END; $$;

-- three more audited tables, for measuring private.audit_actor() beyond expenses
CREATE TABLE IF NOT EXISTS public.invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, invoice_number text,
  customer_id uuid, total_amount numeric, status text DEFAULT 'draft');
CREATE TABLE IF NOT EXISTS public.customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, name text, balance numeric DEFAULT 0);
CREATE TABLE IF NOT EXISTS public.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, name text, stock_quantity numeric DEFAULT 0);

-- The drawer pin, as the repo's 20261209144000 has it: the stored balance is derived.
CREATE OR REPLACE FUNCTION public.pin_cash_register_balance()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_sum numeric;
BEGIN
  SELECT COALESCE(SUM(CASE
                        WHEN t.transaction_type IN ('income','transfer_in')  THEN  t.amount
                        WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
                        ELSE 0 END), 0)
    INTO v_sum FROM public.cash_transactions t WHERE t.register_id = NEW.id;
  NEW.current_balance := ROUND(COALESCE(NEW.opening_balance, 0) + v_sum, 2);
  RETURN NEW;
END;
$f$;
CREATE TRIGGER trg_pin_cash_register_balance BEFORE UPDATE ON public.cash_registers
  FOR EACH ROW EXECUTE FUNCTION public.pin_cash_register_balance();

-- The balance chain as the repo has it (20261205170000): balance_after is computed on insert
-- and the register's stored balance is recomputed from its movements.
CREATE OR REPLACE FUNCTION public.cash_transaction_set_balance_after()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_opening numeric; v_sum numeric; v_signed numeric;
BEGIN
  SELECT r.opening_balance INTO v_opening FROM public.cash_registers r WHERE r.id = NEW.register_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CASH_REGISTER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  v_signed := CASE WHEN NEW.transaction_type IN ('income','transfer_in') THEN NEW.amount
                   WHEN NEW.transaction_type IN ('expense','transfer_out') THEN -NEW.amount
                   ELSE 0 END;
  SELECT COALESCE(SUM(CASE WHEN t.transaction_type IN ('income','transfer_in') THEN t.amount
                           WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
                           ELSE 0 END),0) INTO v_sum
    FROM public.cash_transactions t WHERE t.register_id = NEW.register_id;
  NEW.balance_after := ROUND(COALESCE(v_opening,0) + v_sum + v_signed, 2);
  RETURN NEW;
END; $f$;
CREATE TRIGGER trg_cash_balance_after BEFORE INSERT ON public.cash_transactions
  FOR EACH ROW EXECUTE FUNCTION public.cash_transaction_set_balance_after();

CREATE OR REPLACE FUNCTION public.recompute_register_balance(p_register_id uuid)
 RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_opening numeric; v_sum numeric; v_new numeric;
BEGIN
  SELECT r.opening_balance INTO v_opening FROM public.cash_registers r WHERE r.id = p_register_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CASH_REGISTER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  SELECT COALESCE(SUM(CASE WHEN t.transaction_type IN ('income','transfer_in') THEN t.amount
                           WHEN t.transaction_type IN ('expense','transfer_out') THEN -t.amount
                           ELSE 0 END),0) INTO v_sum
    FROM public.cash_transactions t WHERE t.register_id = p_register_id;
  v_new := ROUND(COALESCE(v_opening,0) + v_sum, 2);
  UPDATE public.cash_registers SET current_balance = v_new WHERE id = p_register_id;
  RETURN v_new;
END; $f$;

CREATE OR REPLACE FUNCTION public.trg_recompute_after_movement()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
BEGIN
  PERFORM public.recompute_register_balance(COALESCE(NEW.register_id, OLD.register_id));
  RETURN NULL;
END; $f$;
CREATE TRIGGER zzz_recompute_cash_balance AFTER INSERT OR UPDATE OR DELETE ON public.cash_transactions
  FOR EACH ROW EXECUTE FUNCTION public.trg_recompute_after_movement();

-- journal table + audit trigger, so the repair path's journal rows can be measured
CREATE TABLE IF NOT EXISTS public.journals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, journal_number text,
  source_type text, source_id uuid, total_amount numeric);


-- The API's own grants, so a column revoke can be observed for what it is.
GRANT USAGE ON SCHEMA public TO authenticated, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;

-- Supabase's default grant, reproduced so the column work can be measured against it.
GRANT UPDATE ON public.expenses TO authenticated;

-- --- local-only additions for the entry-point/effect work (not part of the repo) ---------
CREATE TABLE IF NOT EXISTS private.writer_allowlist (
  fn text PRIMARY KEY, note text, allowed_cols text[]
);
INSERT INTO private.writer_allowlist(fn,note,allowed_cols)
VALUES ('approve_expense_posted','اعتماد مصروف',ARRAY['status','approved_by'])
ON CONFLICT (fn) DO NOTHING;

CREATE OR REPLACE FUNCTION public.create_journal_for_expense(_expense_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE _exp record; _jid uuid;
BEGIN
  SELECT e.* INTO _exp FROM public.expenses e WHERE e.id = _expense_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found'; END IF;
  SELECT id INTO _jid FROM public.journals WHERE source_type='expense' AND source_id=_expense_id LIMIT 1;
  IF _jid IS NOT NULL THEN RETURN jsonb_build_object('success',true,'skipped',true,'journal_id',_jid); END IF;
  INSERT INTO public.journals(tenant_id,journal_number,source_type,source_id,total_amount)
  VALUES (_exp.tenant_id,'EXP-'||to_char(now(),'YYYYMMDD')||'-'||substr(gen_random_uuid()::text,1,6),
         'expense',_expense_id,_exp.amount)
  RETURNING id INTO _jid;
  RETURN jsonb_build_object('success',true,'journal_id',_jid);
END $$;

ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS expenses_api_all ON public.expenses;
CREATE POLICY expenses_api_all ON public.expenses FOR ALL TO authenticated USING (true) WITH CHECK (true);

-- auth.users: the real Supabase schema has this table and user_tenants.user_id references it.
CREATE TABLE IF NOT EXISTS auth.users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  instance_id uuid, aud text, role text, email text,
  encrypted_password text, email_confirmed_at timestamptz,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now()
);

-- custom_roles + the guard the real schema installs on user_roles.
CREATE TABLE IF NOT EXISTS public.custom_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL UNIQUE, description text,
  color text DEFAULT '#6b7280', is_system boolean DEFAULT false, is_active boolean DEFAULT true,
  tenant_id uuid, base_role public.app_role, created_at timestamptz DEFAULT now());
ALTER TABLE public.user_roles ADD COLUMN IF NOT EXISTS custom_role_id uuid;
CREATE OR REPLACE FUNCTION public.guard_user_roles_custom_role() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $fn$
declare v_base public.app_role;
begin
  if new.custom_role_id is null then
    if new.role = 'admin'::public.app_role then return new; end if;
    raise exception 'CUSTOM_ROLE_REQUIRED' using errcode = '23514';
  end if;
  select base_role into v_base from public.custom_roles where id = new.custom_role_id;
  if v_base is not null and v_base <> new.role then
    raise exception 'CUSTOM_ROLE_BASE_ROLE_MISMATCH' using errcode = '23514';
  end if;
  return new;
end $fn$;
DROP TRIGGER IF EXISTS trg_guard_user_roles_custom_role ON public.user_roles;
CREATE TRIGGER trg_guard_user_roles_custom_role BEFORE INSERT OR UPDATE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_roles_custom_role();

-- Reproduce the CI constraint locally: custom_roles.tenant_id -> tenants(id).
ALTER TABLE public.custom_roles DROP CONSTRAINT IF EXISTS custom_roles_tenant_id_fkey;
ALTER TABLE public.custom_roles ADD CONSTRAINT custom_roles_tenant_id_fkey
  FOREIGN KEY (tenant_id) REFERENCES public.tenants(id);
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_user_id_fkey;
ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_id_fkey
  FOREIGN KEY (user_id) REFERENCES auth.users(id);
ALTER TABLE public.user_tenants DROP CONSTRAINT IF EXISTS user_tenants_user_id_fkey;
ALTER TABLE public.user_tenants ADD CONSTRAINT user_tenants_user_id_fkey
  FOREIGN KEY (user_id) REFERENCES auth.users(id);

-- chart_of_accounts + posting_account_map, matching the real schema's columns.
CREATE TYPE public.account_type AS ENUM ('asset','liability','equity','revenue','expense');
CREATE TYPE public.balance_type AS ENUM ('debit','credit');
CREATE TABLE IF NOT EXISTS public.chart_of_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, code text NOT NULL,
  name text NOT NULL, name_en text, account_type public.account_type NOT NULL,
  parent_id uuid, is_active boolean DEFAULT true, normal_balance public.balance_type NOT NULL,
  current_balance numeric DEFAULT 0, description text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE TABLE IF NOT EXISTS public.posting_account_map (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL,
  posting_key text NOT NULL, account_id uuid NOT NULL, description text,
  created_at timestamptz DEFAULT now(), UNIQUE (tenant_id, posting_key));

-- The real overdraw guard, loaded from the migration instead of a stub.
create or replace function public.cash_transaction_set_balance_after()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_opening numeric;
  v_sum numeric;
  v_current numeric;
  v_signed numeric;
  v_new numeric;
begin
  -- lock the register row before reading anything that feeds the sum
  select r.opening_balance into v_opening
    from public.cash_registers r
   where r.id = new.register_id
   for update;
  if not found then
    raise exception 'CASH_REGISTER_NOT_FOUND' using errcode = 'P0002',
      hint = 'الصندوق غير موجود، مفيش حركة اتسجلت.';
  end if;

  if new.transaction_type in ('income', 'transfer_in') then
    v_signed := coalesce(new.amount, 0);
  elsif new.transaction_type in ('expense', 'transfer_out') then
    v_signed := -coalesce(new.amount, 0);
  else
    raise exception 'UNKNOWN_CASH_TRANSACTION_TYPE' using errcode = 'P0001',
      hint = format('نوع الحركة "%s" غير معروف، لازم يكون income أو expense أو transfer_in أو transfer_out.',
                    coalesce(new.transaction_type, 'NULL'));
  end if;

  select coalesce(sum(case
                        when t.transaction_type in ('income', 'transfer_in') then t.amount
                        when t.transaction_type in ('expense', 'transfer_out') then -t.amount
                        else 0
                      end), 0)
    into v_sum
    from public.cash_transactions t
   where t.register_id = new.register_id;

  v_current := round(coalesce(v_opening, 0) + v_sum, 2);
  v_new := round(v_current + v_signed, 2);

  if v_signed < 0 and v_new < 0 then
    raise exception 'INSUFFICIENT_FUNDS' using errcode = 'P0001',
      hint = format('الرصيد غير كافي: المطلوب %s والمتاح %s.', round(abs(v_signed), 2), v_current);
  end if;

  new.balance_after := v_new;
  return new;
end
$function$;

create trigger zzz_cash_balance_before
  before insert on public.cash_transactions
  for each row execute function public.cash_transaction_set_balance_after();
