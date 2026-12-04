-- FIX-001 chunk 2 (prepared, NOT applied yet): the line-item tables were the only ones
-- in this group still readable by every member of the tenant.
--
-- Measured before this change (probe as each role, real rows in the test tenant):
--   credit_note_items      : 1 row, visible to all six roles including موارد بشرية
--   purchase_invoice_items : 4 rows, visible to all six roles including sales and viewer
--   the headers are already gated by 20261204088000_financial_tables_read_gates.sql
--   (credit_notes -> invoices/view, purchase_invoices -> purchase_orders/view), and all
--   writes on both pairs already carry a section check.
--
-- Screens and roles: /credit-notes and /reports/returns are in the sidebar for admin,
-- sales and accountant; the purchase invoices screen sits behind purchase orders, which
-- the warehouse role already holds. CreditNotesPage hides its create action for every
-- other role, and the partial-return button in the customer profile now follows the same
-- permission.
--
-- Additive only: two restrictive SELECT policies. No existing policy is dropped or replaced.
-- journal_reversals stays untouched: create_journal_reversal is SECURITY DEFINER owned by
-- postgres (row security does not apply), and nothing in the client reads the table.

create policy credit_note_items_section_select on public.credit_note_items
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'invoices', 'view'));

create policy purchase_invoice_items_section_select on public.purchase_invoice_items
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'purchase_orders', 'view'));
