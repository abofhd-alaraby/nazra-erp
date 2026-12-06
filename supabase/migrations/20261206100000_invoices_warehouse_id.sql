-- Decision د-1 (approved 2026-12-06): an optional warehouse on the invoice.
-- Nullable: existing invoices keep NULL and nothing changes for them.
-- FK follows the document convention already used by goods_receipts and delivery_notes (ON DELETE RESTRICT).
-- Rollback: supabase/rollbacks/20261206100000_invoices_warehouse_id.rollback.sql

alter table public.invoices add column if not exists warehouse_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'invoices_warehouse_id_fkey'
      and conrelid = 'public.invoices'::regclass
  ) then
    alter table public.invoices
      add constraint invoices_warehouse_id_fkey
      foreign key (warehouse_id) references public.warehouses(id) on delete restrict;
  end if;
end $$;

create index if not exists idx_invoices_warehouse on public.invoices(warehouse_id);

comment on column public.invoices.warehouse_id is
  'Optional warehouse for the invoice (decision د-1). NULL = not specified; existing invoices stay NULL.';
