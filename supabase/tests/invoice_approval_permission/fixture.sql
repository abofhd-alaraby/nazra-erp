-- Minimal, self-contained schema for the acceptance tests of
-- 20261207200000_invoice_approval_permission_and_self_approval_log.sql.
--
-- What is REAL here (not a copy that can drift):
--   * public.effective_permission_item and public.check_permission_item are loaded verbatim from
--     supabase/migrations/20261204075100_missing_objects_functions_triggers.sql by run.sh.
--   * public.approve_invoice_posted and public.guard_invoice_self_approval are the migration's own
--     definitions — they are what is being tested.
-- What is a stub on purpose:
--   * public.post_invoice_journal — this package does not change posting, so it returns a uuid.
--   * auth.uid(), has_role, is_platform_admin, get_current_tenant — thin stand-ins for the
--     Supabase runtime, reading the same GUCs the real ones read.
-- Everything else is only what the migration touches: a SIMPLIFIED schema. There are no RLS
-- policies, no other invoice triggers and no journals table here, so a green run proves the logic
-- of these two functions and of the grant rule — not the behaviour of the production schema.

-- Supabase roles, created only when missing so the script is re-runnable on a scratch database.
do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role; end if;
end
$roles$;

create schema if not exists auth;

create or replace function auth.uid() returns uuid
language sql stable as $$
  select coalesce(
           nullif(current_setting('request.jwt.claim.sub', true), ''),
           nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
         )::uuid
$$;

create type public.app_role as enum ('admin','accountant','sales','warehouse','hr','viewer');

create or replace function public.get_current_tenant() returns uuid
language sql stable as $$
  select coalesce(
           nullif(current_setting('test.tenant', true), ''),
           nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'tenant_id'
         )::uuid
$$;

create table public.user_roles (
  user_id uuid not null,
  role public.app_role not null,
  tenant_id uuid not null,
  custom_role_id uuid
);

create or replace function public.has_role(_user_id uuid, _role public.app_role) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.role = _role)
$$;

create or replace function public.is_platform_admin() returns boolean
language sql stable as $$ select false $$;

create table public.custom_roles (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid,
  name text not null,
  base_role public.app_role,
  is_active boolean default true
);

create table public.permission_catalog (
  key text primary key,
  section text not null,
  label_ar text not null,
  group_key text not null default 'extra',
  sensitive boolean not null default false,
  enforcement text not null default 'app',
  sort_order integer not null default 100
);
insert into public.permission_catalog (key, section, label_ar) values
  ('invoices.approve','invoices','الاعتماد'),
  ('invoices.change_price','invoices','تغيير السعر'),
  ('invoices.apply_discount','invoices','تطبيق خصم');

create table public.role_permission_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  role_id uuid not null references public.custom_roles(id),
  item_key text not null references public.permission_catalog(key),
  allowed boolean not null default false,
  created_at timestamptz not null default now(),
  unique (role_id, item_key)
);

create table public.user_permission_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  user_id uuid not null,
  item_key text not null references public.permission_catalog(key),
  allowed boolean not null,
  created_by uuid,
  updated_at timestamptz not null default now(),
  unique (tenant_id, user_id, item_key)
);

create table public.profiles (
  id uuid primary key,
  full_name text not null
);

create table public.activity_logs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid,
  user_id uuid,
  action text not null,
  entity_type text not null,
  entity_id text,
  entity_name text,
  old_values jsonb,
  new_values jsonb,
  ip_address text,
  correlation_id text,
  created_at timestamptz not null default now()
);

create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  invoice_number text not null,
  created_by uuid,
  status text not null default 'pending',
  approval_status text,
  approved_by uuid,
  approved_at timestamptz,
  approval_source text,
  total_amount numeric not null default 0,
  submitted_at timestamptz,
  rejection_reason text,
  created_at timestamptz not null default now()
);

create or replace function public.post_invoice_journal(_invoice_id uuid) returns uuid
language sql security definer set search_path to 'public' as $$
  select gen_random_uuid()
$$;

-- ---------------------------------------------------------------- data
-- tenant aaaaaaaa-…, users:
--   admin 1111…  (no custom role, as handle_new_user creates tenant owners)
--   accountant 2222…  → custom role 1 (base_role accountant)
--   sales 3333…       → custom role 2 (base_role sales)
--   accountant 5555…  → custom role 3 (base_role NULL, used only by accountants)
--   accountant 6666… + viewer 7777… → custom role 4 (base_role NULL, mixed)
--   viewer 4444…      → custom role 5 (base_role NULL, used only by a viewer)
insert into public.profiles (id, full_name) values
  ('11111111-1111-1111-1111-111111111111','المدير'),
  ('22222222-2222-2222-2222-222222222222','المحاسب'),
  ('33333333-3333-3333-3333-333333333333','المبيعات'),
  ('44444444-4444-4444-4444-444444444444','المشاهد');

insert into public.custom_roles (id, tenant_id, name, base_role) values
  ('cccccccc-0000-0000-0000-000000000001','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','محاسب','accountant'),
  ('cccccccc-0000-0000-0000-000000000002','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','مبيعات','sales'),
  ('cccccccc-0000-0000-0000-000000000003','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','كاستم بلا أساس',null),
  ('cccccccc-0000-0000-0000-000000000004','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','كاستم مختلط',null),
  ('cccccccc-0000-0000-0000-000000000005','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','مشاهد',null);

insert into public.user_roles (user_id, role, tenant_id, custom_role_id) values
  ('11111111-1111-1111-1111-111111111111','admin','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',null),
  ('22222222-2222-2222-2222-222222222222','accountant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000001'),
  ('33333333-3333-3333-3333-333333333333','sales','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000002'),
  ('44444444-4444-4444-4444-444444444444','viewer','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000005'),
  ('55555555-5555-5555-5555-555555555555','accountant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000003'),
  ('66666666-6666-6666-6666-666666666666','accountant','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000004'),
  ('77777777-7777-7777-7777-777777777777','viewer','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','cccccccc-0000-0000-0000-000000000004');

-- The fixture's own stand-ins must not be anon-callable either: run.sh ends with the repo's
-- FIX-051 guard (scripts/check-function-grants.sh), which fails on any public function anon can
-- execute. The real database has the same grants on the real functions.
revoke all on function public.get_current_tenant() from public, anon;
revoke all on function public.has_role(uuid, public.app_role) from public, anon;
revoke all on function public.is_platform_admin() from public, anon;
revoke all on function public.post_invoice_journal(uuid) from public, anon;
grant execute on function public.get_current_tenant() to authenticated, service_role;
grant execute on function public.has_role(uuid, public.app_role) to authenticated, service_role;
grant execute on function public.is_platform_admin() to authenticated, service_role;
grant execute on function public.post_invoice_journal(uuid) to authenticated, service_role;
