-- 20261204072000_missing_objects_tables
-- Dated 20261204072000, before the migrations that use these tables (20261204073000 and later), so a
-- database built from scratch creates them first. The file is idempotent, so running it later on the
-- live database changes nothing.
-- Tables and one column that existed in the live database but had no migration in this repo.
-- They were created by hand (see supabase/repairs/*.sql for the originals of the first four),
-- or directly on the database (permission_catalog, role_permission_items, user_permission_items,
-- private.state_log, private.security_events, private.writer_allowlist).
-- Definitions were read from the live catalog (columns, constraints, indexes, RLS, policies, grants).
-- Everything is idempotent: on the live database this migration changes nothing.
-- Policies that later migrations add on top of these tables (section checks, approval rules) stay
-- in those migrations; only the base policies live here.
-- Not included: rows. permission_catalog and private.writer_allowlist hold seed/config data.

-- ---------------------------------------------------------------------------
-- 1. approval_requests (base; later migrations add the restrictive policies and guards)
-- ---------------------------------------------------------------------------
create table if not exists public.approval_requests (
  id uuid primary key default gen_random_uuid(),
  entity_id uuid not null,
  request_type text not null default 'invoice',
  reason text not null default '',
  requested_by uuid not null references auth.users(id),
  status text not null default 'pending',
  resolved_by uuid references auth.users(id),
  resolved_at timestamptz,
  resolution_reason text,
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  tenant_id uuid references public.tenants(id)
);
create index if not exists approval_requests_tenant_status_idx on public.approval_requests (tenant_id, status);
alter table public.approval_requests enable row level security;

-- Policies on approval_requests come from 20261204330000 and later; none are created here.

-- ---------------------------------------------------------------------------
-- 2. customer_contacts and payment_promises
-- ---------------------------------------------------------------------------
create table if not exists public.customer_contacts (
  id uuid not null default gen_random_uuid(),
  tenant_id uuid not null default public.get_current_tenant(),
  customer_id uuid not null,
  name text not null,
  role text,
  phone text,
  email text,
  is_primary boolean not null default false,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  constraint customer_contacts_pkey primary key (id),
  constraint customer_contacts_customer_id_fkey foreign key (customer_id) references public.customers(id),
  constraint customer_contacts_tenant_id_fkey foreign key (tenant_id) references public.tenants(id)
);
create index if not exists customer_contacts_customer_idx on public.customer_contacts using btree (customer_id);
create index if not exists customer_contacts_tenant_customer_idx on public.customer_contacts using btree (tenant_id, customer_id);
alter table public.customer_contacts enable row level security;

create table if not exists public.payment_promises (
  id uuid not null default gen_random_uuid(),
  tenant_id uuid not null default public.get_current_tenant(),
  customer_id uuid not null,
  invoice_id uuid,
  promised_date date not null,
  amount numeric(14,2) not null,
  status text not null default 'pending',
  notes text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  constraint payment_promises_pkey primary key (id),
  constraint payment_promises_amount_check check (amount > 0),
  constraint payment_promises_customer_id_fkey foreign key (customer_id) references public.customers(id),
  constraint payment_promises_invoice_id_fkey foreign key (invoice_id) references public.invoices(id),
  constraint payment_promises_status_check check (status = any (array['pending'::text, 'kept'::text, 'broken'::text, 'cancelled'::text])),
  constraint payment_promises_tenant_id_fkey foreign key (tenant_id) references public.tenants(id)
);
create index if not exists payment_promises_customer_idx on public.payment_promises using btree (customer_id);
create index if not exists payment_promises_invoice_idx on public.payment_promises using btree (invoice_id);
create index if not exists payment_promises_tenant_customer_idx on public.payment_promises using btree (tenant_id, customer_id, created_at desc);
alter table public.payment_promises enable row level security;

drop policy if exists customer_contacts_select on public.customer_contacts;
create policy customer_contacts_select on public.customer_contacts as permissive for select to authenticated
  using ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant())));
drop policy if exists customer_contacts_insert on public.customer_contacts;
create policy customer_contacts_insert on public.customer_contacts as permissive for insert to authenticated
  with check ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant()))
    and exists (select 1 from public.customers c where c.id = customer_contacts.customer_id and c.tenant_id = customer_contacts.tenant_id));
drop policy if exists customer_contacts_update on public.customer_contacts;
create policy customer_contacts_update on public.customer_contacts as permissive for update to authenticated
  using ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant())))
  with check ((tenant_id = (select public.get_current_tenant()))
    and exists (select 1 from public.customers c where c.id = customer_contacts.customer_id and c.tenant_id = customer_contacts.tenant_id));

drop policy if exists payment_promises_select on public.payment_promises;
create policy payment_promises_select on public.payment_promises as permissive for select to authenticated
  using ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant())));
drop policy if exists payment_promises_insert on public.payment_promises;
create policy payment_promises_insert on public.payment_promises as permissive for insert to authenticated
  with check ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant()))
    and exists (select 1 from public.customers c where c.id = payment_promises.customer_id and c.tenant_id = payment_promises.tenant_id)
    and (invoice_id is null or exists (select 1 from public.invoices i where i.id = payment_promises.invoice_id and i.tenant_id = payment_promises.tenant_id and i.customer_id = payment_promises.customer_id)));
drop policy if exists payment_promises_update on public.payment_promises;
create policy payment_promises_update on public.payment_promises as permissive for update to authenticated
  using ((tenant_id = (select public.get_current_tenant())) and (select public.is_tenant_member((select auth.uid()), public.get_current_tenant())))
  with check ((tenant_id = (select public.get_current_tenant()))
    and exists (select 1 from public.customers c where c.id = payment_promises.customer_id and c.tenant_id = payment_promises.tenant_id));

-- ---------------------------------------------------------------------------
-- 3. permission tables
-- ---------------------------------------------------------------------------
create table if not exists public.user_permission_overrides (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  user_id uuid not null,
  section text not null,
  can_view boolean,
  can_create boolean,
  can_edit boolean,
  can_delete boolean,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  unique (tenant_id, user_id, section)
);
create index if not exists idx_upo_user on public.user_permission_overrides (user_id, tenant_id);
alter table public.user_permission_overrides enable row level security;
drop policy if exists upo_select_self_or_admin on public.user_permission_overrides;
create policy upo_select_self_or_admin on public.user_permission_overrides as permissive for select to authenticated
  using (user_id = auth.uid() or public.has_role(auth.uid(), 'admin'::public.app_role));
drop policy if exists upo_write_admin on public.user_permission_overrides;
create policy upo_write_admin on public.user_permission_overrides as permissive for all to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

create table if not exists public.permission_catalog (
  key text primary key,
  section text not null,
  label_ar text not null,
  group_key text not null,
  sensitive boolean not null default false,
  enforcement text not null default 'app',
  sort_order integer not null default 100,
  created_at timestamptz not null default now(),
  constraint permission_catalog_enforcement_check check (enforcement = any (array['rls'::text, 'trigger'::text, 'app'::text])),
  constraint permission_catalog_group_key_check check (group_key = any (array['view'::text, 'write'::text, 'delete'::text, 'sensitive'::text, 'extra'::text]))
);
alter table public.permission_catalog enable row level security;
drop policy if exists permission_catalog_read on public.permission_catalog;
create policy permission_catalog_read on public.permission_catalog as permissive for select to authenticated using (true);

create table if not exists public.role_permission_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  role_id uuid not null references public.custom_roles(id),
  item_key text not null references public.permission_catalog(key),
  allowed boolean not null default false,
  created_at timestamptz not null default now(),
  unique (role_id, item_key)
);
alter table public.role_permission_items enable row level security;
drop policy if exists rpi_read_tenant on public.role_permission_items;
create policy rpi_read_tenant on public.role_permission_items as permissive for select to authenticated
  using (tenant_id = public.get_current_tenant());
drop policy if exists rpi_write_admin on public.role_permission_items;
create policy rpi_write_admin on public.role_permission_items as permissive for all to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

create table if not exists public.user_permission_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  user_id uuid not null,
  item_key text not null references public.permission_catalog(key),
  allowed boolean not null,
  created_by uuid,
  updated_at timestamptz not null default now(),
  unique (tenant_id, user_id, item_key)
);
alter table public.user_permission_items enable row level security;
drop policy if exists upi_select_self_or_admin on public.user_permission_items;
create policy upi_select_self_or_admin on public.user_permission_items as permissive for select to authenticated
  using (user_id = auth.uid() or public.has_role(auth.uid(), 'admin'::public.app_role));
drop policy if exists upi_write_admin on public.user_permission_items;
create policy upi_write_admin on public.user_permission_items as permissive for all to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant())
  with check (public.has_role(auth.uid(), 'admin'::public.app_role) and tenant_id = public.get_current_tenant());

-- table privileges as on the live database: authenticated and service_role, nothing for anon
do $$
declare t text;
begin
  foreach t in array array['approval_requests','customer_contacts','payment_promises','user_permission_overrides',
                           'permission_catalog','role_permission_items','user_permission_items'] loop
    execute format('revoke all on public.%I from public, anon', t);
    execute format('grant all on public.%I to authenticated, service_role', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 4. fiscal_periods.status (a sync trigger in the next migration keeps it equal to is_closed)
-- ---------------------------------------------------------------------------
alter table public.fiscal_periods add column if not exists status text not null default 'open';

-- ---------------------------------------------------------------------------
-- 5. private schema: state log, security events, writer allowlist
-- ---------------------------------------------------------------------------
create schema if not exists private;

create table if not exists private.state_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  tbl text not null,
  op text not null,
  row_id uuid,
  tenant_id uuid,
  changed text[],
  old_vals jsonb,
  new_vals jsonb,
  auth_uid uuid,
  db_user text,
  jwt_role text,
  writer text,
  doc_locked boolean,
  verdict text not null
);
create index if not exists state_log_at_idx on private.state_log using btree (at);

create table if not exists private.security_events (
  id bigserial primary key,
  at timestamptz not null default now(),
  kind text not null,
  fn text,
  field text,
  sent text,
  server_value text,
  user_id uuid,
  tenant_id uuid,
  doc_id uuid
);

create table if not exists private.writer_allowlist (
  fn text primary key,
  note text
);

revoke all on private.state_log, private.security_events, private.writer_allowlist from public, anon, authenticated, service_role;
grant select on private.writer_allowlist to authenticated, service_role;
