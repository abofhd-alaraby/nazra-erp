# Permissions v21: page -> section key -> tables (enforcement map)

Derived statically from `supabase/migrations/*.sql` (policies that call
`check_section_permission(auth.uid(), '<key>', '<action>')`). Not measured on a live database.
The screen page name is NOT assumed to equal the RLS key: the key is the `section` column in
`user_permission_matrix`.

| Screen page (SECTIONS key) | RLS section key | Tables guarded (action) |
|---|---|---|
| dashboard | dashboard | none found (ui_only) |
| customers | customers | customers, customer_addresses, customer_contacts, customer_communications, customer_reminders, payment_promises |
| quotations | quotations (also legacy `sales`) | quotations, quotation_items (legacy: quotes, quote_items, delivery_notes under `sales`) |
| sales_orders | sales_orders | sales_orders, sales_order_items, approval_requests/records (create, view) |
| invoices | invoices | invoices, invoice_items, credit_notes, credit_note_items, approval_requests/records |
| products | products | products, product_variants, price_lists, price_list_items |
| inventory | inventory | product_stock, stock_movements, warehouses, goods_receipts(+items), delivery_notes (view) |
| purchase_orders | purchase_orders (also `purchases`) | purchase_orders, purchase_order_items, purchase_invoices (view), approval_requests/records |
| suppliers | suppliers | suppliers, supplier_notes, supplier_payments (view) |
| payments | payments (supplier side: `supplier_payments`) | payments, payment_promises |
| accounting | accounting | chart_of_accounts, journals, journal_entries, fiscal_periods, cost centers, departments, projects |
| expenses | expenses | expenses, expense_categories, approval_requests/records |
| treasury | treasury (also `cash_transactions`) | cash_registers, cash_transactions, bank_accounts (view) |
| employees | employees | employees |
| attendance | attendance | attendance_records, leave_requests |
| tasks | tasks | none found (ui_only) |
| reports | reports | report_templates |
| settings | settings | company_settings (edit, view), approval_requests/records (edit) |

Extra features (print, export, cancel, edit_after_approval, discount, change_price, cost_price,
margin, purchase_price) and document approval are stored in the new tables only. No existing
function or policy reads them, so they are `ui_only` until an enforcement decision is made.
