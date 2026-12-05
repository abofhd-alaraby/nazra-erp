-- 20261205000700_document_numbering_triggers.sql
--
-- Step 2 of the approved numbering design: every document type takes its number
-- from public.next_doc_number() instead of a MAX+1, a sequence or Math.random().
--
-- Additive in behaviour, not in objects: this adds one trigger function and 14
-- triggers. It does not drop or edit any existing function or trigger. The old
-- number triggers stay in place and still run first; this trigger runs last
-- (name sorts after them) and takes the value over whenever it looks machine
-- generated, so the final number is always PREFIX-YYYY-NNNNN.
--
-- A hand-written number is left alone: seeds and imports use TST-… or other
-- shapes that do not match the machine patterns below. That keeps
-- supabase/seeds/* working unchanged.
--
-- The year is the year of insertion. A document backdated to an earlier year
-- gets the current year. Passing a date column as the third trigger argument
-- switches a table to the document's own date; journals already do that.
--
-- Types: QT (quotes + legacy quotations, one shared counter), INV, SO, PO, PINV,
-- GR, DN, CN, PAY, EXP, TXN, JRN, REV, JV.
--
-- Applied with the counters migration 20261205000600.

begin;

-- ---------------------------------------------------------------------------
-- 1. Generic number assignment
--    TG_ARGV[0] = prefix, TG_ARGV[1] = number column, TG_ARGV[2] = optional date column
-- ---------------------------------------------------------------------------
create or replace function public.assign_doc_number()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_prefix  text    := TG_ARGV[0];
  v_col     text    := TG_ARGV[1];
  v_datecol text    := coalesce(TG_ARGV[2], '');
  v_row     jsonb   := to_jsonb(NEW);
  v_current text    := v_row ->> (TG_ARGV[1]);
  v_tenant  uuid;
  v_year    integer;
  v_date    date;
begin
  if v_datecol <> '' and (v_row ->> v_datecol) is not null then
    v_date := (v_row ->> v_datecol)::date;
  end if;
  v_year := coalesce(extract(year from v_date)::integer, extract(year from now())::integer);

  -- Machine-generated shapes we take over:
  --   PREFIX-YYYYMM-NNN        the UI generators
  --   PREFIX-YYYYMMDD-XXXXXX   the save_* functions (random hex)
  --   PREFIX-YYYYMMDD-NNNN     the old sequence triggers
  --   PREFIX-YYYY-<digits>     the broken gen_quote_number output
  if v_current is null
     or v_current = ''
     or v_current ~ ('^' || v_prefix
        || '-(?:[0-9]{6}-[0-9]{3}|[0-9]{8}-[0-9a-f]{6}|[0-9]{8}-[0-9]{4}|[0-9]{4}-[0-9]+)$')
  then
    v_tenant := (v_row ->> 'tenant_id')::uuid;
    v_row := jsonb_set(
      v_row,
      array[v_col],
      to_jsonb(public.next_doc_number(v_tenant, v_prefix, v_year))
    );
    NEW := jsonb_populate_record(NEW, v_row);
  end if;

  return NEW;
end;
$fn$;

comment on function public.assign_doc_number() is
  'BEFORE INSERT trigger: replaces a machine-generated document number with next_doc_number(tenant, prefix, year). Hand-written numbers (TST-…) are left untouched.';

revoke all on function public.assign_doc_number() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Journals: JRN, and the REV / JV variants that share journal_number
-- ---------------------------------------------------------------------------
create or replace function public.assign_journal_number()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_current text := NEW.journal_number;
  v_prefix  text;
  v_year    integer;
begin
  if v_current is not null and v_current ~ '^REV-' then
    v_prefix := 'REV';
  elsif v_current is not null and v_current ~ '^JV-' then
    v_prefix := 'JV';
  elsif v_current is null
     or v_current = ''
     or v_current ~ '^(?:JRN-(?:[0-9]{8}-[0-9]{4}|[0-9]{6}-[0-9]{3})|JRN-[0-9]{4}-[0-9]+)$'
  then
    v_prefix := 'JRN';
  else
    return NEW;  -- hand-written journal number, leave it
  end if;

  v_year := coalesce(
    extract(year from NEW.journal_date)::integer,
    extract(year from now())::integer
  );

  NEW.journal_number := public.next_doc_number(NEW.tenant_id, v_prefix, v_year);
  return NEW;
end;
$fn$;

comment on function public.assign_journal_number() is
  'BEFORE INSERT on journals: JRN-YYYY-NNNNN for normal entries, REV-/JV- prefixes routed to their own counters.';

revoke all on function public.assign_journal_number() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Triggers — one per table. Named zz_* so they run after any existing
--    BEFORE INSERT trigger that also touches the number.
-- ---------------------------------------------------------------------------
do $trg$
declare
  r record;
begin
  for r in
    select * from (values
      ('invoices',          'invoice_number',   'INV',  ''),
      ('sales_orders',      'order_number',     'SO',   ''),
      ('purchase_orders',   'order_number',     'PO',   ''),
      ('purchase_invoices', 'invoice_number',   'PINV', ''),
      ('goods_receipts',    'receipt_number',   'GR',   ''),
      ('delivery_notes',    'delivery_number',  'DN',   ''),
      ('credit_notes',      'credit_note_number','CN',  ''),
      ('payments',          'payment_number',   'PAY',  ''),
      ('expenses',          'expense_number',   'EXP',  ''),
      ('cash_transactions', 'transaction_number','TXN', ''),
      ('quotes',            'quote_number',     'QT',   ''),
      ('quotations',        'quotation_number', 'QT',   '')
    ) as t(tbl, col, prefix, datecol)
  loop
    if to_regclass(format('public.%I', r.tbl)) is null then
      raise notice 'trigger %: skipped, table % not found', r.prefix, r.tbl;
      continue;
    end if;
    execute format('drop trigger if exists %I on public.%I', 'zz_doc_number_' || r.tbl, r.tbl);
    execute format(
      'create trigger %I before insert on public.%I for each row execute function public.assign_doc_number(%L, %L, %L)',
      'zz_doc_number_' || r.tbl, r.tbl, r.prefix, r.col, r.datecol
    );
    raise notice 'trigger installed: %.% -> %', r.tbl, r.col, r.prefix;
  end loop;

  if to_regclass('public.journals') is not null then
    drop trigger if exists zz_doc_number_journals on public.journals;
    create trigger zz_doc_number_journals
      before insert on public.journals
      for each row execute function public.assign_journal_number();
    raise notice 'trigger installed: journals.journal_number -> JRN/REV/JV';
  end if;
end
$trg$;

commit;
