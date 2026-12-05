# Permissions v21: measured enforcement map

Source: live measurement, build mx8tpxum-aoo3, 2026-12-04 ~18:22 EET (read-only probes, transaction rolled back).
The code copy is `src/lib/permissions/enforcementMap.ts`. The row badges it used to drive were removed on Mohamed's decision (2026-12-05); it now only supplies the table list for the approval notice. Regenerate it when policies change.

Badge per row:
- **مطبّق**: the database denies the action when the permission is off.
- **جزئي**: denial works on the main table, but a policy opened by a role check lets the action through on the tables listed in the tooltip.
- **واجهة فقط — غير مطبّق**: no policy reads this permission.

Sections with no enforcement: dashboard, treasury, attendance, reports, tasks.
Denial works (view/create/edit/delete, minus the partial tables in `BYPASS_TABLES`): customers, accounting, expenses, employees, suppliers, settings, sales_orders, quotations.
Edit stays open by role: invoices, products, inventory (product_stock, stock_movements), purchase_orders.
approval_requests and approval_records: any user of the company can create, edit and delete them, so granting `*.approve` is not protected. The approval table says so on screen.
Note: a denial holds only until the user is given another section on the same table; then the role check opens it.

Phase 2 (not in this branch): guard on user_permission_matrix, tenant condition on read policies, one effective-permission function, `*.approve` checked in the approval path, cache and audit triggers, a description column on permission_catalog.
