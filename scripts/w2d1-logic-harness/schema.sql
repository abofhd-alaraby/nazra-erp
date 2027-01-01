create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin
  if not exists (select 1 from pg_type where typname='document_status') then
    create type public.document_status as enum ('draft','pending','paid','cancelled');
  end if;
end $$;
create table if not exists public.tenants(id uuid primary key, name text, slug text, is_active boolean default true);
create table if not exists public.customers(id uuid primary key, name text, tenant_id uuid, is_active boolean default true);
create table if not exists public.products(id uuid primary key, name text, tenant_id uuid, is_active boolean default true, cost_price numeric);
create table if not exists public.invoices(id uuid primary key, invoice_number text, status public.document_status default 'pending',
  approval_status text default 'pending', tenant_id uuid, total_amount numeric default 0, subtotal numeric default 0,
  paid_amount numeric default 0, due_date date, customer_id uuid, created_at timestamptz default now());
create table if not exists public.invoice_items(id uuid primary key, invoice_id uuid, product_id uuid, quantity numeric default 1,
  unit_price numeric default 0, total_price numeric default 0, tenant_id uuid);
create table if not exists public.user_tenants(user_id uuid, tenant_id uuid, role text, is_default boolean);
create table if not exists public.user_roles(user_id uuid, tenant_id uuid, role text, custom_role_id uuid);
create table if not exists public.custom_roles(id uuid primary key, name text, tenant_id uuid, base_role text, is_active boolean);
create table if not exists public.chart_of_accounts(tenant_id uuid, code text, current_balance numeric default 0);
create table if not exists public.cash_registers(tenant_id uuid, current_balance numeric default 0, is_active boolean);
create table if not exists public.quotes(tenant_id uuid);
drop materialized view if exists public.mv_dashboard_counts;
create materialized view public.mv_dashboard_counts as
  select tenant_id, count(*)::bigint as customers_count, 0::bigint as products_count, 0::bigint as invoices_count
  from public.customers group by tenant_id with no data;
create or replace function public.is_approved_invoice(_status public.document_status, _approval text)
returns boolean language sql immutable as $$
  select coalesce(_approval,'') = 'approved' and _status <> 'cancelled'::public.document_status $$;
create or replace function public.get_current_tenant() returns uuid language sql stable as $$
  select tenant_id from public.user_tenants where user_id = auth.uid() order by is_default desc nulls last limit 1 $$;
