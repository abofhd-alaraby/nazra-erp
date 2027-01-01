-- 20261204088000_financial_tables_read_gates.sql
-- Additive: RESTRICTIVE SELECT policies only; no existing policy replaced, no data touched.
-- Every member of the tenant could read supplier payments, purchase invoices, credit
-- notes, goods receipts, delivery notes, cash registers, cash transactions and bank
-- accounts. That exposed cost, margin, bank balances and cash to a sales user.
-- Reads now follow the owning section; writes keep whatever gate they already had.
--   supplier_payments                     -> suppliers/view   (accountant, admin)
--   purchase_invoices                     -> purchase_orders/view
--   credit_notes                          -> invoices/view
--   goods_receipts                        -> inventory/view
--   delivery_notes                        -> sales_orders/view or inventory/view
--   cash_registers, cash_transactions,
--   bank_accounts                         -> treasury/view
-- check_section_permission returns true for admin, so admin keeps full access.

create policy supplier_payments_section_select on public.supplier_payments
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'suppliers', 'view'));

create policy purchase_invoices_section_select on public.purchase_invoices
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'purchase_orders', 'view'));

create policy credit_notes_section_select on public.credit_notes
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'invoices', 'view'));

create policy goods_receipts_section_select on public.goods_receipts
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'inventory', 'view'));

create policy delivery_notes_section_select on public.delivery_notes
  as restrictive for select to authenticated
  using (
    public.check_section_permission(auth.uid(), 'sales_orders', 'view')
    or public.check_section_permission(auth.uid(), 'inventory', 'view')
  );

create policy cash_registers_section_select on public.cash_registers
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'treasury', 'view'));

create policy cash_transactions_section_select on public.cash_transactions
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'treasury', 'view'));

create policy bank_accounts_section_select on public.bank_accounts
  as restrictive for select to authenticated
  using (public.check_section_permission(auth.uid(), 'treasury', 'view'));
