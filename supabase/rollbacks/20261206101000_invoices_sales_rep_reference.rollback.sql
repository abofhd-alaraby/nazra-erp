-- rollback for 20261206101000_invoices_sales_rep_reference.sql
alter table public.invoices drop column if exists sales_rep;
alter table public.invoices drop column if exists reference_number;
