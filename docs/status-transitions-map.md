# Status transitions map for the 8 parent documents (measured 2026-12-04 14:32 Cairo; read from the live DB and the repo at fixer/pending-designs)

Source of each row: (DB) = a live SECURITY DEFINER function, read from pg_proc; (UI) = a direct table write by the front end, read from src/ (text search, so dynamic table names are not covered);
(EDGE) = edge function in supabase/functions. Roles: the "who" column is the permission check the code makes (check_section_permission(section, action)); admin always passes.
Which of sales / accountant / warehouse hold each section permission depends on role_section_permissions rows and user overrides: NOT mapped per role here (غير مقاس).

## Enums (live)
invoices, sales_orders, purchase_orders, quotations: document_status = draft, pending, approved, completed, cancelled
quotes: quote_status = draft, sent, accepted, rejected, expired, converted
goods_receipts: draft, posted, cancelled | delivery_notes: draft, in_transit, delivered, cancelled | purchase_invoices: draft, posted, paid, cancelled
There is NO transition-check trigger on any of the 8 tables (triggers listed in the live catalog: numbering, totals, protect_posted_* for posted/delivered rows, tenant default, audit, FIX-088 log). Any status value can be written by anyone RLS lets update the row.

## Legal transitions that exist in code today
| Doc | From -> To | Path | Who (check) | Notes |
|---|---|---|---|---|
| invoices | (none) -> pending | UI InvoiceFormDialog via save_invoice_with_items (DB, FIX-087) | invoices create/edit | the form always sends status 'pending', payment_status 'pending'; FIX-087 stores pending/pending/0/own id on insert |
| invoices | any -> pending (edit) | same RPC | invoices edit | an edit of an approved invoice resets it to pending (kept as is, owner decision open) |
| invoices | any -> cancelled | void_invoice (DB) | invoices delete | refused if already cancelled or has payments; creates the reversing journal; does NOT touch customer balance |
| invoices | order -> invoice (insert, status from the function) | convert_order_to_invoice (DB) | invoices create + sales_orders edit | also sets sales_orders.status = completed |
| invoices | payment_status/paid_amount only | process-payment (EDGE, service_role) | has_role/permission in function | status unchanged |
| invoices | approval_status draft -> pending -> approved / rejected | approve-invoice (EDGE) | approvals | a separate column (approval_status), NOT status |
| invoices | credit note effects | confirm_credit_note / cancel_credit_note (DB) | admin or accountant | change payment_status/paid_amount |
| sales_orders | (none) -> pending | UI SalesOrderFormDialog insert/update (header always status 'pending') | sales_orders create/edit | direct table write; every edit sends 'pending' again |
| sales_orders | (none) -> draft | UI useConvertDocument (quotation -> order) direct insert | none beyond RLS | |
| sales_orders | draft/pending -> completed | convert_order_to_invoice (DB) | see invoices | refuses a cancelled order; no UI path to cancel or approve a sales order exists in src (text search) |
| purchase_orders | (none) -> pending | UI PurchaseOrderFormDialog (header 'pending') | purchase_orders create/edit | same pattern as sales_orders; no UI cancel/approve/complete path found |
| quotations | (none) -> draft | UI QuotationFormDialog (header 'draft'), QuotationDetailsPage duplicate | quotations create/edit | no status-change UI found |
| quotes | draft -> sent / accepted / rejected | UI QuotesPage via quotationRepository.updateStatus (direct table update, any value) | quotes edit (RLS) | the only UI direct status change; no from-state check, any status can be written |
| quotes | sent/accepted -> converted | convert_quote_to_order (DB) | sales_orders create + edit | refuses converted, non accepted/sent, expired, no items |
| goods_receipts | draft -> posted | post_goods_receipt (DB) | inventory edit | refuses non-draft; stock moves in trigger apply_gr_stock_on_post |
| goods_receipts | draft/posted -> cancelled | cancel_goods_receipt (DB) | inventory delete | posted -> cancelled reverses stock |
| delivery_notes | draft/in_transit -> delivered | post_delivery_note (DB, FIX-089a fixed) | sales_orders edit | stock moves in apply_dn_stock_on_post |
| delivery_notes | draft/delivered -> cancelled | cancel_delivery_note (DB) | sales_orders delete | delivered -> cancelled reverses stock |
| delivery_notes | invoice -> draft (insert) | convert_invoice_to_delivery (DB) | sales_orders create | |
| purchase_invoices | draft -> posted | post_purchase_invoice (DB) | purchase_orders edit | requires matching receipt checks; journal failure raises JOURNAL_FAILED |
| purchase_invoices | posted -> paid | not found in repo or DB functions (text search): probably set by supplier payment code (record_supplier_payment, DB) | accounting | unverified |
| purchase_invoices | cancelled | no function found | | unverified |

## Not found (so under the proposed rule these would be blocked unless a path is added)
- No code path to: approve/complete/cancel a sales order, purchase order or quotation; in_transit for delivery notes; reject a purchase invoice. quotes.expired is never written by code found.
- Direct status writes by the UI today: quotes (sent/accepted/rejected) and the header 'pending'/'draft' resend on edit of sales_orders, purchase_orders, quotations (not via RPC). Measured in docs/measurement/ui_paths_state_log.sql: any role that RLS lets update can write any status on a draft row.

## Implication for the partner's rule (not enforced, nothing applied)
- Rule "unlocked: status only as a legal transition": the two UI direct paths above need a map (quotes: draft->sent->accepted|rejected; the header resend must be dropped or allowed as same-value). Everything else already goes through DB functions, which would set the app.writer flag (FIX-089 covers the 14; save_* are not on the list, they must not change status of a locked doc).
- Proposed map to enforce later (to be confirmed): sales_orders / purchase_orders / quotations: draft <-> pending (edit), pending|draft -> approved -> completed (convert), any unlocked -> cancelled (admin only); quotes: draft -> sent -> accepted|rejected|expired, accepted|sent -> converted (function only); invoices: pending/approved by save RPC, cancelled only by void_invoice; posted/delivered/paid only by the posting functions.
