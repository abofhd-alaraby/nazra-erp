-- Decision د-2 (approved 2026-12-06): sales rep and reference number on the invoice.
-- Both nullable text; nothing existing is rewritten.
-- Rollback: supabase/rollbacks/20261206101000_invoices_sales_rep_reference.rollback.sql

alter table public.invoices add column if not exists sales_rep text;
alter table public.invoices add column if not exists reference_number text;

comment on column public.invoices.sales_rep is 'Sales rep name on the invoice (decision د-2). NULL = not specified.';
comment on column public.invoices.reference_number is 'External reference / PO number printed on the invoice (decision د-2). NULL = not specified.';
