-- rollback for 20261206104000_invoice_approved_definition.sql
drop trigger if exists trg_sync_invoice_status on public.invoices;
drop function if exists public.sync_invoice_status();
drop function if exists public.is_approved_invoice(public.document_status, text);
