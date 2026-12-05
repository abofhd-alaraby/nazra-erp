-- 20261205000600_document_numbering_counters.sql
--
-- Atomic document numbering — step 1 of the approved design.
--
-- APPLIED 2026-12-05 09:06 Africa/Cairo to project duturldzxmligtqhnzwx, from the
-- Supabase dashboard SQL editor rather than the CLI, so it is NOT recorded in
-- supabase_migrations.schema_migrations. This file, with this timestamp, is the
-- record of the applied state; any later inventory has to account for it.
--
-- Format: PREFIX-YYYY-NNNNN (Gregorian year, 5 digits, zero padded).
-- One counter row per (tenant, prefix, year), so every company starts at 1 and
-- no company ever sees another company's sequence.
-- next_doc_number() takes a row lock through INSERT ... ON CONFLICT DO UPDATE,
-- so two concurrent callers never get the same value, and neither has to scan
-- the documents table.
--
-- Additive only. This migration:
--   * creates public.document_counters
--   * creates public.next_doc_number(uuid, text, integer, integer)
--   * seeds counters from numbers that already use the new format, without
--     changing any row
-- It does not rename, delete, renumber or modify any existing row, column,
-- trigger or function. Switching the generators over to next_doc_number() is a
-- separate, later change.
--
-- Types and prefixes (14):
--   QT   quotes.quote_number            INV  invoices.invoice_number
--   SO   sales_orders.order_number      PO   purchase_orders.order_number
--   PINV purchase_invoices.invoice_number
--   GR   goods_receipts.receipt_number  DN   delivery_notes.delivery_number
--   CN   credit_notes.credit_note_number
--   PAY  payments.payment_number        EXP  expenses.expense_number
--   TXN  cash_transactions.transaction_number
--   JRN  journals.journal_number
--   REV  reversal journals (journals.journal_number today, random suffix)
--   JV   manual journals   (journals.journal_number today, random suffix)
-- REV and JV have no number column of their own, so they seed nothing.
--
-- Why the current generators are replaced:
--   * public.gen_quote_number() takes MAX(digits of quote_number)+1. The stored
--     value carries the year, so after the first insert the "sequence" it reads
--     is the whole number: QT-2026-00001 -> 202600001 -> +1 -> 202600002, and
--     lpad(...,5,'0') never shortens a longer value, so the field leaves the
--     5-digit shape and keeps growing. There is no lock either, so two inserts
--     in the same moment read the same MAX.
--   * the UI generators (INV, SO, PO, QT, PAY) use Math.random()*1000 with no
--     uniqueness check at all.

begin;

-- ---------------------------------------------------------------------------
-- 1. Counters
-- ---------------------------------------------------------------------------
create table if not exists public.document_counters (
  tenant_id  uuid        not null,
  prefix     text        not null,
  doc_year   integer     not null,
  last_value bigint      not null default 0,
  updated_at timestamptz not null default now(),
  constraint document_counters_pkey primary key (tenant_id, prefix, doc_year),
  constraint document_counters_prefix_fmt check (prefix ~ '^[A-Z]{2,6}$'),
  constraint document_counters_year_fmt check (doc_year between 2000 and 2999),
  constraint document_counters_value_nonneg check (last_value >= 0)
);

comment on table public.document_counters is
  'Atomic per-tenant, per-prefix, per-year counters for document numbers (PREFIX-YYYY-NNNNN). Seeded only from numbers that already use that format; never renumbers existing documents. No FK to tenants on purpose: adding one would change what happens when a tenant row is deleted.';

comment on column public.document_counters.last_value is
  'Highest number already handed out for this tenant, prefix and year.';

alter table public.document_counters enable row level security;

revoke all on table public.document_counters from public, anon, authenticated;
grant select on table public.document_counters to service_role;

-- ---------------------------------------------------------------------------
-- 2. next_doc_number()
-- ---------------------------------------------------------------------------
create or replace function public.next_doc_number(
  _tenant_id uuid,
  _prefix    text,
  _doc_year  integer default extract(year from now())::integer,
  _width     integer default 5
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_next bigint;
begin
  if _tenant_id is null then
    raise exception 'next_doc_number: tenant_id is required' using errcode = '22023';
  end if;
  if _prefix is null or _prefix !~ '^[A-Z]{2,6}$' then
    raise exception 'next_doc_number: invalid prefix %', _prefix using errcode = '22023';
  end if;
  if _doc_year is null or _doc_year not between 2000 and 2999 then
    raise exception 'next_doc_number: invalid year %', _doc_year using errcode = '22023';
  end if;
  if _width is null or _width not between 1 and 12 then
    raise exception 'next_doc_number: invalid width %', _width using errcode = '22023';
  end if;

  -- One statement, one row lock on (tenant_id, prefix, doc_year). A concurrent
  -- caller for the same tenant waits on that row for the duration of its
  -- transaction and then gets the next value. Different tenants never wait on
  -- each other.
  insert into public.document_counters as c (tenant_id, prefix, doc_year, last_value, updated_at)
  values (_tenant_id, _prefix, _doc_year, 1, now())
  on conflict on constraint document_counters_pkey do update
    set last_value = c.last_value + 1,
        updated_at = now()
  returning c.last_value into v_next;

  return _prefix || '-' || _doc_year::text || '-' || lpad(v_next::text, _width, '0');
end;
$fn$;

comment on function public.next_doc_number(uuid, text, integer, integer) is
  'Returns the next document number for one tenant as PREFIX-YYYY-NNNNN. Atomic: one row lock per (tenant, prefix, year).';

revoke all on function public.next_doc_number(uuid, text, integer, integer) from public, anon;
grant execute on function public.next_doc_number(uuid, text, integer, integer) to service_role;

-- ---------------------------------------------------------------------------
-- 3. Seed counters from numbers that already use the new format
--    Reads only: never updates a document, never renumbers anything.
--    A number is counted only if it matches ^PREFIX-YYYY-NNNNN exactly, so a
--    counter never inherits a different or a broken shape (today's QT values
--    are e.g. QT-2026-20261 and do not match, so they seed nothing).
--    Missing tables or columns are skipped with a notice instead of failing.
-- ---------------------------------------------------------------------------
do $seed$
declare
  r       record;
  v_rows  integer;
  v_total integer := 0;
begin
  for r in
    select * from (values
      ('INV',  'public', 'invoices',          'invoice_number'),
      ('SO',   'public', 'sales_orders',      'order_number'),
      ('PO',   'public', 'purchase_orders',   'order_number'),
      ('JRN',  'public', 'journals',          'journal_number'),
      ('EXP',  'public', 'expenses',          'expense_number'),
      ('TXN',  'public', 'cash_transactions', 'transaction_number'),
      ('PAY',  'public', 'payments',          'payment_number'),
      ('CN',   'public', 'credit_notes',      'credit_note_number'),
      ('GR',   'public', 'goods_receipts',    'receipt_number'),
      ('DN',   'public', 'delivery_notes',    'delivery_number'),
      ('PINV', 'public', 'purchase_invoices', 'invoice_number'),
      ('QT',   'public', 'quotes',            'quote_number')
    ) as t(prefix, sch, tbl, col)
  loop
    if to_regclass(format('%I.%I', r.sch, r.tbl)) is null then
      raise notice 'seed %: skipped, table %.% not found', r.prefix, r.sch, r.tbl;
      continue;
    end if;

    if not exists (
      select 1
        from information_schema.columns
       where table_schema = r.sch
         and table_name   = r.tbl
         and column_name  = r.col
    ) then
      raise notice 'seed %: skipped, column %.%.% not found', r.prefix, r.sch, r.tbl, r.col;
      continue;
    end if;

    if not exists (
      select 1
        from information_schema.columns
       where table_schema = r.sch
         and table_name   = r.tbl
         and column_name  = 'tenant_id'
    ) then
      raise notice 'seed %: skipped, %.% has no tenant_id', r.prefix, r.sch, r.tbl;
      continue;
    end if;

    execute format(
      'insert into public.document_counters (tenant_id, prefix, doc_year, last_value)
       select tenant_id,
              %1$L::text,
              left(split_part(%2$I, ''-'', 2), 4)::integer,
              max(split_part(%2$I, ''-'', 3)::bigint)
         from %3$I.%4$I
        where %2$I ~ %5$L
        group by 1, 3
       on conflict on constraint document_counters_pkey do nothing',
      r.prefix, r.col, r.sch, r.tbl, '^' || r.prefix || '-[0-9]{4}-[0-9]{5}$'
    );

    get diagnostics v_rows = row_count;
    v_total := v_total + v_rows;
    raise notice 'seed %: % counter row(s) from %.%', r.prefix, v_rows, r.sch, r.tbl;
  end loop;

  raise notice 'seed: % counter row(s) inserted in total', v_total;
end
$seed$;

commit;
