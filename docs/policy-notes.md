# Policy notes (decisions about access that look like gaps but are not, or are pending)

## delivery_note_items: tenant-wide SELECT (dni_select)
Stated reason (project owner side, 2026-12-04 12:18): the table holds quantities, products and notes only, no money columns,
no cross-company access, and company-wide reads inside the tenant are an operating choice that makes the daily check easier for accountant and sales.
Reopen this decision as soon as a money column is added to delivery_note_items. Same reasoning applies to delivery_notes if the reviewer reports it.
Status in the repo: migration 20261204280000 (f56c9e0) added a RESTRICTIVE policy mirroring the parent delivery_notes (sales_orders/view OR inventory/view). It conflicts with this note and is awaiting a keep/revert decision. The table is empty, so nothing was lost either way.

## warehouse reads purchase_invoices with amounts
Tied to the money-masking decision (Mohamed). Not changed.

## warehouse can edit/delete price lists
Warehouse custom role has products = view/create/edit/delete. Configuration, needs confirmation that it is intended.

## FIX-050
Protection is the trigger guard_profile_activation. The column grant authenticated:UPDATE on profiles.is_active stays on purpose; no extra layer.

## supabase_admin default privileges
Cannot be changed from the migration role (permission denied). Functions created by supabase_admin are not covered by 20261204270000; migrations run as postgres.
