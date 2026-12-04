# Policy notes (decisions about access that look like gaps but are not, or are pending)

## delivery_note_items: company-wide SELECT with a ceiling that matches delivery_notes (final wording, decided 2026-12-04 12:21)
Reads inside the tenant stay company-wide: the table holds quantities, products and notes only, no money columns, no cross-company access, and company-wide reads are an operating choice for the daily check by accountant and sales.
A RESTRICTIVE ceiling (sales_orders/view OR inventory/view, migration 20261204280000) matches delivery_notes, so both tables behave the same. The ceiling affects hr only (measured: no effect on accountant, sales, warehouse, viewer).
Reopen this decision as soon as a money column is added to delivery_note_items.

## Section naming: quotations vs sales_orders (FIX-075, open, measured, nothing changed)
Table `quotes` (7 rows, the sales-cycle table used by /quotes and save_quotation_with_items) is governed by section `sales_orders` in every policy and in the save guard.
The UI route /quotes is mapped to section `quotations` (navSectionMap, sidebar), and table `quotations` (1 row) is governed by `quotations`. So the page gate and the data gate use different sections for the same screen.
All six custom roles currently carry identical quotations and sales_orders flags, so nobody is affected today by role. See report for the 2 user-level overrides.

## warehouse reads purchase_invoices with amounts
Tied to the money-masking decision (Mohamed). Not changed.

## warehouse can edit/delete price lists
Warehouse custom role has products = view/create/edit/delete. Configuration, needs confirmation that it is intended.

## FIX-050
Protection is the trigger guard_profile_activation. The column grant authenticated:UPDATE on profiles.is_active stays on purpose; no extra layer.

## supabase_admin default privileges
Cannot be changed from the migration role (permission denied). Functions created by supabase_admin are not covered by 20261204270000; migrations run as postgres.
