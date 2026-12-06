-- rollback for 20261206100000_invoices_warehouse_id.sql
drop index if exists public.idx_invoices_warehouse;
alter table public.invoices drop constraint if exists invoices_warehouse_id_fkey;
alter table public.invoices drop column if exists warehouse_id;
