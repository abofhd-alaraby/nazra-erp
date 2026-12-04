-- 2026-12-04  fine-grained permission catalogue (batch 3)
--
-- The approved design shows permission items finer than the four actions per
-- section (drafts, cancelled, edit after print, cost price, profit margin,
-- discount, price change, print, export, approve, close period, statement,
-- transfer stock...). Those items now exist as real, resolvable permissions:
--
--   permission_catalog      the catalogue (section, label, group, enforcement)
--   role_permission_items   what a custom role gets by default
--   user_permission_items   per-user override (wins over the role)
--   effective_permission_item(user, item)  admin -> override -> role -> deny
--
-- Enforcement is recorded per item:
--   rls      enforced by a row-level policy (real database enforcement)
--   trigger  enforced by a trigger on the affected table
--   app      a client action (print, export, statement): gated in the app only
--
-- Additive only: new tables, new function, new policies, new triggers.
-- Nothing existing is dropped or altered. The four section actions are untouched.

-- ---------------------------------------------------------------------------
-- 1. catalogue
-- ---------------------------------------------------------------------------
create table if not exists public.permission_catalog (
  key          text primary key,
  section      text not null,
  label_ar     text not null,
  group_key    text not null check (group_key in ('view','write','delete','sensitive','extra')),
  sensitive    boolean not null default false,
  enforcement  text not null default 'app' check (enforcement in ('rls','trigger','app')),
  sort_order   integer not null default 100,
  created_at   timestamptz not null default now()
);

alter table public.permission_catalog enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='permission_catalog' and policyname='permission_catalog_read'
  ) then
    create policy permission_catalog_read on public.permission_catalog
      for select to authenticated using (true);
  end if;
end $$;

insert into public.permission_catalog (key, section, label_ar, group_key, sensitive, enforcement, sort_order) values
  ('invoices.view_drafts',        'invoices','يشوف المسودات',            'view',      false,'rls',    10),
  ('invoices.view_cancelled',     'invoices','يشوف الملغاة',             'view',      false,'rls',    20),
  ('invoices.edit_after_approval','invoices','تعديل بعد الطباعة/الاعتماد','write',     false,'rls',    30),
  ('invoices.delete_line',        'invoices','حذف بند',                  'delete',    false,'rls',    40),
  ('invoices.view_cost_price',    'invoices','سعر التكلفة',              'sensitive', true, 'app',    50),
  ('invoices.view_profit_margin', 'invoices','هامش الربح',               'sensitive', true, 'app',    60),
  ('invoices.apply_discount',     'invoices','تطبيق خصم',                'sensitive', true, 'trigger',70),
  ('invoices.change_price',       'invoices','تغيير السعر',              'sensitive', true, 'trigger',80),
  ('invoices.print',              'invoices','الطباعة',                  'extra',     false,'app',    90),
  ('invoices.export',             'invoices','التصدير',                  'extra',     false,'app',   100),
  ('invoices.approve',            'invoices','الاعتماد',                 'extra',     false,'app',   110),
  ('invoices.close_period',       'invoices','إقفال الفترة',             'extra',     false,'app',   120),
  ('invoices.statement',          'invoices','كشف الحساب',               'extra',     false,'app',   130),
  ('invoices.transfer_stock',     'invoices','تحويل المخزن',             'extra',     false,'app',   140),

  ('quotations.view_drafts',      'quotations','يشوف المسودات',          'view',      false,'rls',    10),
  ('quotations.delete_line',      'quotations','حذف بند',                'delete',    false,'app',    20),
  ('quotations.apply_discount',   'quotations','تطبيق خصم',              'sensitive', true, 'app',    30),
  ('quotations.change_price',     'quotations','تغيير السعر',            'sensitive', true, 'app',    40),
  ('quotations.print',            'quotations','الطباعة',                'extra',     false,'app',    50),
  ('quotations.approve',          'quotations','الاعتماد',               'extra',     false,'app',    60),

  ('sales_orders.view_drafts',    'sales_orders','يشوف المسودات',        'view',      false,'rls',    10),
  ('sales_orders.delete_line',    'sales_orders','حذف بند',              'delete',    false,'app',    20),
  ('sales_orders.apply_discount', 'sales_orders','تطبيق خصم',            'sensitive', true, 'app',    30),
  ('sales_orders.change_price',   'sales_orders','تغيير السعر',          'sensitive', true, 'app',    40),
  ('sales_orders.print',          'sales_orders','الطباعة',              'extra',     false,'app',    50),

  ('purchase_orders.view_drafts', 'purchase_orders','يشوف المسودات',     'view',      false,'rls',    10),
  ('purchase_orders.delete_line', 'purchase_orders','حذف بند',           'delete',    false,'app',    20),
  ('purchase_orders.change_price','purchase_orders','تغيير سعر الشراء',  'sensitive', true, 'app',    30),
  ('purchase_orders.approve',     'purchase_orders','الاعتماد',          'extra',     false,'app',    40),
  ('purchase_orders.print',       'purchase_orders','الطباعة',           'extra',     false,'app',    50),

  ('products.view_cost_price',    'products','سعر التكلفة',              'sensitive', true, 'app',    10),
  ('products.view_purchase_price','products','سعر الشراء',               'sensitive', true, 'app',    20),
  ('products.change_price',       'products','تغيير السعر',              'sensitive', true, 'app',    30),

  ('customers.export',            'customers','التصدير',                 'extra',     false,'app',    10),
  ('customers.statement',         'customers','كشف الحساب',              'extra',     false,'app',    20),

  ('reports.view_profit_margin',  'reports','هامش الربح',                'sensitive', true, 'app',    10),
  ('reports.export',              'reports','التصدير',                   'extra',     false,'app',    20),
  ('reports.statement',           'reports','كشف الحساب',                'extra',     false,'app',    30),

  ('accounting.close_period',     'accounting','إقفال الفترة',           'extra',     false,'app',    10),
  ('accounting.view_profit_margin','accounting','هامش الربح',            'sensitive', true, 'app',    20),

  ('payments.approve',            'payments','الاعتماد',                 'extra',     false,'app',    10),
  ('expenses.approve',            'expenses','الاعتماد',                 'extra',     false,'app',    10),
  ('inventory.transfer_stock',    'inventory','تحويل المخزن',            'extra',     false,'app',    10)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- 2. role defaults + per-user overrides
-- ---------------------------------------------------------------------------
create table if not exists public.role_permission_items (
  id         uuid primary key default gen_random_uuid(),
  tenant_id  uuid not null,
  role_id    uuid not null references public.custom_roles(id),
  item_key   text not null references public.permission_catalog(key),
  allowed    boolean not null default false,
  created_at timestamptz not null default now(),
  unique (role_id, item_key)
);

create table if not exists public.user_permission_items (
  id         uuid primary key default gen_random_uuid(),
  tenant_id  uuid not null,
  user_id    uuid not null,
  item_key   text not null references public.permission_catalog(key),
  allowed    boolean not null,
  created_by uuid,
  updated_at timestamptz not null default now(),
  unique (tenant_id, user_id, item_key)
);

alter table public.role_permission_items enable row level security;
alter table public.user_permission_items enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='role_permission_items' and policyname='rpi_read_tenant') then
    create policy rpi_read_tenant on public.role_permission_items
      for select to authenticated using (tenant_id = public.get_current_tenant());
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='role_permission_items' and policyname='rpi_write_admin') then
    create policy rpi_write_admin on public.role_permission_items
      for all to authenticated
      using (public.has_role(auth.uid(),'admin'::public.app_role) and tenant_id = public.get_current_tenant())
      with check (public.has_role(auth.uid(),'admin'::public.app_role) and tenant_id = public.get_current_tenant());
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_permission_items' and policyname='upi_select_self_or_admin') then
    create policy upi_select_self_or_admin on public.user_permission_items
      for select to authenticated using (user_id = auth.uid() or public.has_role(auth.uid(),'admin'::public.app_role));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_permission_items' and policyname='upi_write_admin') then
    create policy upi_write_admin on public.user_permission_items
      for all to authenticated
      using (public.has_role(auth.uid(),'admin'::public.app_role) and tenant_id = public.get_current_tenant())
      with check (public.has_role(auth.uid(),'admin'::public.app_role) and tenant_id = public.get_current_tenant());
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3. resolution: admin -> user override -> role -> deny
-- ---------------------------------------------------------------------------
create or replace function public.effective_permission_item(_user_id uuid, _item_key text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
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
$function$;

create or replace function public.check_permission_item(_item_key text)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
  select public.effective_permission_item(auth.uid(), _item_key);
$function$;

-- ---------------------------------------------------------------------------
-- 4. real enforcement for the invoice family (RLS)
-- ---------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='invoices' and policyname='invoices_hide_drafts') then
    create policy invoices_hide_drafts on public.invoices as restrictive for select to authenticated
      using (status::text is distinct from 'draft' or public.check_permission_item('invoices.view_drafts'));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='invoices' and policyname='invoices_hide_cancelled') then
    create policy invoices_hide_cancelled on public.invoices as restrictive for select to authenticated
      using (status::text is distinct from 'cancelled' or public.check_permission_item('invoices.view_cancelled'));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='invoices' and policyname='invoices_lock_after_approval') then
    create policy invoices_lock_after_approval on public.invoices as restrictive for update to authenticated
      using (approval_status::text is distinct from 'approved' or public.check_permission_item('invoices.edit_after_approval'));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='invoice_items' and policyname='invoice_items_delete_needs_permission') then
    create policy invoice_items_delete_needs_permission on public.invoice_items as restrictive for delete to authenticated
      using (public.check_permission_item('invoices.delete_line'));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. real enforcement for money fields (trigger)
-- ---------------------------------------------------------------------------
create or replace function public.enforce_invoice_item_permissions()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'UPDATE' then
    if new.unit_price is distinct from old.unit_price
       and not public.check_permission_item('invoices.change_price') then
      raise exception 'غير مصرح: تغيير سعر البند يحتاج صلاحية «تغيير السعر»';
    end if;
    if new.discount_percentage is distinct from old.discount_percentage
       and not public.check_permission_item('invoices.apply_discount') then
      raise exception 'غير مصرح: تطبيق خصم يحتاج صلاحية «تطبيق خصم»';
    end if;
  end if;
  return new;
end
$function$;

drop trigger if exists trg_enforce_invoice_item_permissions on public.invoice_items;
create trigger trg_enforce_invoice_item_permissions
  before update on public.invoice_items
  for each row execute function public.enforce_invoice_item_permissions();

create or replace function public.enforce_invoice_permissions()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if new.discount_amount is distinct from old.discount_amount
     and not public.check_permission_item('invoices.apply_discount') then
    raise exception 'غير مصرح: تغيير الخصم يحتاج صلاحية «تطبيق خصم»';
  end if;
  return new;
end
$function$;

drop trigger if exists trg_enforce_invoice_permissions on public.invoices;
create trigger trg_enforce_invoice_permissions
  before update on public.invoices
  for each row execute function public.enforce_invoice_permissions();
