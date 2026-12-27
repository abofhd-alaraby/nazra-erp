-- =============================================
-- The two trigger sets the repo installs that the published database does not have
--
-- 1. trg_set_tenant_id on 29 tables. public.set_tenant_id_default() already runs BEFORE INSERT
--    on the same 87 tables (set_tenant_id_default), so a build from scratch fires the same
--    function twice for every insert. The published database carries only set_tenant_id_default.
--    The install bundle on branch chore/install-bundle drops them at provision time; this file
--    drops them in the schema itself, so every path — not only that bundle — gets the same result.
-- 2. on_profile_created_assign_tenant on public.profiles. Removed from the published database
--    deliberately on 2026-12-17: a new profile must not be handed a company automatically.
--
-- Method: the 29 tables are the ones the repo build actually carries the trigger on, listed by
--   name so the file is deterministic; DROP TRIGGER IF EXISTS makes it idempotent.
--
-- NOT APPLIED to the published database — it has neither set.
-- =============================================

BEGIN;

-- 1. duplicate tenant-default triggers
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.attachments;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.cash_transactions;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.company_settings;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.credit_note_items;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.credit_notes;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.customer_addresses;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.customer_communications;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.customer_notes;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.customer_reminders;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.customers;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.employees;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.expenses;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.invoice_items;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.invoices;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.journal_entries;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.journals;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.payments;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.product_stock;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.products;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.purchase_order_items;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.purchase_orders;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.quotation_items;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.quotations;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.sales_order_items;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.sales_orders;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.stock_movements;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.supplier_payments;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.suppliers;
DROP TRIGGER IF EXISTS trg_set_tenant_id ON public.warehouses;

-- 2. automatic company assignment on a new profile
DROP TRIGGER IF EXISTS on_profile_created_assign_tenant ON public.profiles;

COMMIT;
