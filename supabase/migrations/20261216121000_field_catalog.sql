-- 20261216121000  field_catalog: the list of (section, field) pairs that may be controlled
--
-- WHY
-- save_role_field_permissions (20261216090000) guards its writes with a hardcoded array of four
-- names, and PermissionsPage.tsx keeps the same four in a `moneyFields` constant. Two copies of one
-- list, in two languages, and a third reader (useMoneyVisibility) that names three of them again.
-- Adding the money keys that are coming means editing three files per key and hoping the three stay
-- in step. This table is that list, once, in the database.
--
-- WHAT IS IN IT
-- One row per field a screen may switch. A row exists only when something reads it: the gate reads
-- the row, the writer validates against the row, the screen draws the row. A field with no reader is
-- a switch that changes nothing, which is the defect the money gate exists to prevent.
--
-- SEEDED NOW: exactly the four fields the app reads today (useMoneyVisibility): invoices.money,
-- invoices.total_amount, invoices.paid_amount, customers.money.
--
-- NOT SEEDED YET, AND WHY
-- The money-column plan names keys by TABLE (`purchases.money`, `credit_notes.money`,
-- `supplier_payments.money`, …). A field key here is (section, field) and `section` must be one of the
-- 18 sections the screen carries. `purchases`, `credit_notes` and `supplier_payments` are not sections
-- (the sections are purchase_orders, invoices, payments), so seeding them as written would put a key
-- in the catalogue that no screen can ever show — the same hole in a new place. The constraint below
-- makes that impossible. Those rows are seeded by the migration that brings their reader, with the
-- section mapping agreed first.
--
-- INACTIVE MEANS INVISIBLE
-- `is_active = false` is for a field whose reader is not shipped yet. The screen must not draw it at
-- all — a switch on screen that changes nothing is worse than no switch. The writer refuses it.
--
-- WHO CAN WRITE IT: nobody at runtime. RLS is enabled with a read policy only, so the table changes by
-- migration. A runtime writer would let a caller add a field no gate reads.
--
-- NOT DONE HERE (needs a decision, not a migration): a foreign key from role_field_permissions
-- (section, field_name) to this table would make the catalogue authoritative at the data level. It
-- cannot be added while two rows carry `invoices.remaining`, a field no reader asks for; 20261216123000
-- removes those two rows.

create table if not exists public.field_catalog (
  section     text not null,
  field_name  text not null,
  label       text not null,
  hint        text,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  constraint field_catalog_pkey primary key (section, field_name),
  constraint field_catalog_section_not_blank check (btrim(section) <> ''),
  constraint field_catalog_field_not_blank   check (btrim(field_name) <> ''),
  -- A field can only hang off a section the permissions screen carries. This is the same 18 as
  -- save_user_permission_changes and save_role_section_permissions; if a 19th section ships, it is
  -- added in all three places in the same change.
  constraint field_catalog_section_known check (section in (
    'dashboard','customers','quotations','sales_orders','invoices','products','inventory',
    'purchase_orders','suppliers','payments','accounting','expenses','treasury','employees',
    'attendance','tasks','reports','settings'))
);

comment on table public.field_catalog is
  'The (section, field) pairs the permissions screen may switch. A row exists only when a reader exists. Written by migration only.';
comment on column public.field_catalog.is_active is
  'false = documented but not shipped: the screen must not draw it and the writer refuses it.';

alter table public.field_catalog enable row level security;

drop policy if exists field_catalog_read on public.field_catalog;
create policy field_catalog_read on public.field_catalog
  for select to authenticated
  using (true);

-- No insert/update/delete policy on purpose: runtime writes are denied, migrations write it.

insert into public.field_catalog (section, field_name, label, hint, is_active) values
  ('invoices', 'money',
   'مبالغ الفواتير (المفتاح الرئيسي)',
   'يقفل كل أرقام الفواتير: الإجمالي والمدفوع والمتبقي وشريط الأعمار', true),
  ('invoices', 'total_amount',
   'إجمالي الفاتورة',
   'عمود total_amount — عمود حقيقي في جدول الفواتير', true),
  ('invoices', 'paid_amount',
   'المدفوع من الفاتورة',
   'عمود paid_amount — عمود حقيقي في جدول الفواتير', true),
  ('customers', 'money',
   'مبالغ العملاء',
   'أرصدة العملاء وحد الائتمان والكشوف', true)
on conflict (section, field_name) do update set
  label     = excluded.label,
  hint      = excluded.hint,
  is_active = excluded.is_active;

-- Self-check: the table exists, carries exactly the four live fields, and refuses a runtime write.
do $chk$
declare
  v_n int;
begin
  select count(*) into v_n from public.field_catalog where is_active;
  if v_n <> 4 then
    raise exception 'CHECK FAILED: expected 4 active fields, found %', v_n;
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'field_catalog' and cmd <> 'SELECT') then
    raise exception 'CHECK FAILED: field_catalog has a write policy; it must be migration-only';
  end if;

  -- The section guard has to be real, not aspirational.
  begin
    insert into public.field_catalog (section, field_name, label) values ('purchases', 'money', 'x');
    raise exception 'CHECK FAILED: a non-section key was accepted';
  exception
    when check_violation then null;
  end;

  raise notice 'CHECK OK: field_catalog has % active fields, refuses runtime writes and non-section keys', v_n;
end
$chk$;
