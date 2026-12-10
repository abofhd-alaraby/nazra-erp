-- tenant_id_match_live.sql
-- ===========================================================================
-- Makes tenant_id columns match the published database exactly: live has no
-- DEFAULT and no NOT NULL on these, while the migrations declare
-- `tenant_id uuid not null default public.get_current_tenant()`.
-- Split out of the baseline because matching live here means GIVING UP the
-- stricter definition the migrations chose. Generated from live.
-- ===========================================================================
begin;
alter table public.attachments alter column tenant_id drop default;
alter table public.attachments alter column tenant_id drop not null;
alter table public.cash_transactions alter column tenant_id drop default;
alter table public.cash_transactions alter column tenant_id drop not null;
alter table public.company_settings alter column tenant_id drop default;
alter table public.credit_note_items alter column tenant_id drop default;
alter table public.credit_note_items alter column tenant_id drop not null;
alter table public.credit_notes alter column tenant_id drop default;
alter table public.customer_addresses alter column tenant_id drop default;
alter table public.customer_addresses alter column tenant_id drop not null;
alter table public.customer_communications alter column tenant_id drop default;
alter table public.customer_communications alter column tenant_id drop not null;
alter table public.customer_notes alter column tenant_id drop default;
alter table public.customer_notes alter column tenant_id drop not null;
alter table public.customer_reminders alter column tenant_id drop default;
alter table public.customer_reminders alter column tenant_id drop not null;
alter table public.customers alter column tenant_id drop default;
alter table public.customers alter column tenant_id drop not null;
alter table public.employees alter column tenant_id drop default;
alter table public.employees alter column tenant_id drop not null;
alter table public.expenses alter column tenant_id drop default;
alter table public.expenses alter column tenant_id drop not null;
alter table public.invoice_items alter column tenant_id drop default;
alter table public.invoices alter column tenant_id drop default;
alter table public.invoices alter column tenant_id drop not null;
alter table public.journal_entries alter column tenant_id drop default;
alter table public.journal_entries alter column tenant_id drop not null;
alter table public.journals alter column tenant_id drop default;
alter table public.journals alter column tenant_id drop not null;
alter table public.payments alter column tenant_id drop default;
alter table public.payments alter column tenant_id drop not null;
alter table public.product_stock alter column tenant_id drop default;
alter table public.product_stock alter column tenant_id drop not null;
alter table public.products alter column tenant_id drop default;
alter table public.products alter column tenant_id drop not null;
alter table public.purchase_order_items alter column tenant_id drop default;
alter table public.purchase_orders alter column tenant_id drop default;
alter table public.purchase_orders alter column tenant_id drop not null;
alter table public.quotation_items alter column tenant_id drop default;
alter table public.quotations alter column tenant_id drop default;
alter table public.quotations alter column tenant_id drop not null;
alter table public.sales_order_items alter column tenant_id drop default;
alter table public.sales_orders alter column tenant_id drop default;
alter table public.stock_movements alter column tenant_id drop default;
alter table public.stock_movements alter column tenant_id drop not null;
alter table public.supplier_payments alter column tenant_id drop default;
alter table public.supplier_payments alter column tenant_id drop not null;
alter table public.suppliers alter column tenant_id drop default;
alter table public.suppliers alter column tenant_id drop not null;
alter table public.warehouses alter column tenant_id drop default;
commit;