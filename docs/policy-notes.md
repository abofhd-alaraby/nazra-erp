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

## approval_requests: final state (2026-12-04, after commits eab835d..3dd54c8)
- Delete: only status = 'pending' with consumed_at null can be deleted. Any other status, or consumed_at set, is blocked for everyone, admin included (trigger guard_linked_delete). This is the final version after the two changes made today.
- Insert: status must be 'pending', requested_by must equal auth.uid(), consumed_at must be null (restrictive policy approval_requests_insert_state, migration 20261204360000).
- No foreign key points at approval_requests, so there is no ON DELETE CASCADE.
- request_type and approval_chains.entity_type are free text. There is no CHECK, enum or FK. If a chain's entity_type is spelled differently from request_type, the chain never matches, approvers never see the request, and it stays pending with no error. Open item (P2): list the valid values from code, then add a CHECK on both columns.
- Valid values in code today (chain screen, ApprovalChainsPage.tsx:38): invoice, expense, purchase_order, journal. request_type default is 'invoice'. No src/ code inserts into approval_requests; src/ only reads it (approvalRepository, financialApprovalRepository), so request_type writers outside src/ are not inventoried yet.
- Audit: audit_trail has 0 rows for approval_requests and the table has no audit trigger, so deletes here are not logged.

## Expenses: self-approval is allowed, and it must show in the activity log (decided 2026-12-04)
Owner decisions, recorded as voice notes on 2026-12-04 (WhatsApp message ids, EET):
- **Self-approval of an expense is allowed.** 2026-12-04 15:01:30 · `wamid.HBgMMjAxMjgwMjQ3NjQ0FQIAEhggQUNBQUI3RkIwNjA3MzQ5MzI2RkUxMEFEMDAwNTJBMjEA`
- **Its condition: it must be visible in the activity log.** 2026-12-04 15:15:09 · `wamid.HBgMMjAxMjgwMjQ3NjQ0FQIAEhggQUNDNTY0NjBCRTRENDUyQjFBOTgxNzUzNDAwRkE5RjMA`
- **The approval permission can be granted to a named user, not only to a fixed role.** 2026-12-04 15:46:43 · `wamid.HBgMMjAxMjgwMjQ3NjQ0FQIAEhggQUNCQTVCMTlCOTI3NjcyNThFMDAwQURFMDkyOUZGMkIA`
- **Self-rejection: no recorded decision.** Current behaviour stands until one is recorded: a non-admin cannot reject their own expense (`SELF_APPROVAL`), admins can. Changing who may reject is its own decision, not part of the approval decision above.

Nothing else about expense approval is decided or recorded here. Implementation: `approve_expense_posted` writes the explicit `expense_self_approved` activity row; `reject_expense_posted` writes `expense_rejected` in the same transaction as the status change.
