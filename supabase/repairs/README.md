# Repairs — historical register (do not apply)

**الترحيلات هي المصدر الوحيد للمخطط. هذا المجلد سجل تاريخي، ولا يُشغَّل على أي قاعدة.**

SQL in this folder was applied by hand to the published database at some point before it was
folded into `supabase/migrations`. It is kept for the record: what was done, when it entered the
repository, and why. Nothing here is part of a build.

## Rule

A production data repair never goes into a migration, and never runs on a fresh database.
Migrations must produce the same schema on every database, including an empty one. A repair keyed
to production rows or to production state belongs in this folder, with a header saying so.

## Status, measured on a clean build — 2026-12-26

A full build from the repository (280/280 migration files, PostgreSQL 16.2, Supabase-managed
pieces emulated: roles, `auth`, `storage`, `cron`, extensions, default privileges) was run, and each
file below was then applied on top of it to see what it actually does.

| # | file | measured on a clean build |
|---|------|---------------------------|
| 1 | `create_approval_requests.sql` | no effect — the table is already created by the migrations |
| 2 | `fix_tenant2.sql` | no effect — `handle_new_user` is already the current version |
| 3 | `fix_seed.sql` | not measurable locally — assigns `tenant_id` to seeded rows; a clean build has none |
| 4 | `fix_stats.sql` | no effect — `get_customer_stats()` is already the current version |
| 5 | `fix_fiscal.sql` | no effect on the build; its duplicate-period cleanup needs business data |
| 6 | `fix_guard.sql` | no effect — the resulting definition is identical |
| 7 | `fix_company.sql` | no effect on the build; its `company_settings` dedupe needs business data |
| 8 | `fix_po_items_policies.sql` | **fails** — `policy "poi_insert" already exists` (the migrations create all 12 policies) |
| 9 | `fix_sequence_grants.sql` | **regression** — grants `anon` USAGE on the 8 public sequences again (`anon` sequence grants 0 → 8), reopening what `20261210400000_revoke_anon_on_public_sequences` closed |
| 10 | `create_record_supplier_payment.sql` | no effect — the function is already there |
| 11 | `sq_fixed.sql` | **regression** — replaces `save_quotation_with_items` with an older body: drops `POSTED_DOCUMENT_FROZEN`, `private.enforce_field` on status, the status whitelist, and changes the section permission `sales_orders` → `quotes` |
| 12 | `fix_account_balances.sql` | not measurable locally — backfills `chart_of_accounts.current_balance` from journals; a clean build has none |
| 13 | `create_journal_for_purchase_invoice.sql` | no effect — the posting keys and the function are already there |
| 14 | `post_purchase_invoice_v2.sql` | **regression** — replaces `post_purchase_invoice` with an older body: drops `set_config('app.writer')`, the three-way-match guard (`no_goods_receipt`), and changes the section permission `purchase_orders` → `purchases` |
| — | `20261209142300_invoice_paid_amount_measured_values.apply.sql` | one-time correction moved out of migration `20261209142300` on 2026-12-26; already executed on the published database 2026-12-09 12:23 UTC; never runs on a fresh database |

Ten files change nothing on a clean build, one fails, three would roll back guards, and two cannot
be judged without business data. Following this list on a fresh database therefore produces a
**less safe** database than the migrations alone.

## History (do not follow)

The previous instruction in this file was: *"Apply in this order on a fresh project"*, followed by a
numbered list 1–14. That instruction is withdrawn. The list is kept only as the order in which the
files were applied by hand to the published database:

1. `create_approval_requests.sql` — table missing from the migrations
2. `fix_tenant2.sql` — idempotent `handle_new_user`, single default tenant
3. `fix_seed.sql` — assign `tenant_id` to seeded rows
4. `fix_stats.sql` — `get_customer_stats` against a populated view
5. `fix_fiscal.sql` — `fiscal_periods.status` + sync trigger, dedupe periods
6. `fix_guard.sql` — allow derived total updates on posted journals
7. `fix_company.sql` — dedupe `company_settings`, unique index
8. `fix_po_items_policies.sql` — INSERT/UPDATE/DELETE policies on `purchase_order_items`
9. `fix_sequence_grants.sql` — USAGE on all sequences for authenticated/service_role/anon
10. `create_record_supplier_payment.sql` — RPC called by the app, absent from migrations
11. `sq_fixed.sql` — `save_quotation_with_items` with the correct enum cast
12. `fix_account_balances.sql` — maintains `chart_of_accounts.current_balance` by account nature
13. `create_journal_for_purchase_invoice.sql` — `GR_IR` (1250) and `VAT_RECEIVABLE` (1290) posting keys
14. `post_purchase_invoice_v2.sql` — posting a purchase invoice also creates its journal entry

Two notes from the old text, for the record:

- `supplier_payments.payment_number` once needed a default that no file provided. It is now in
  migration `20261205180300_constraints_indexes_defaults.sql` — checked statically, not measured.
- `20261209142300_invoice_paid_amount_measured_values.restore.sql` restores the two rows corrected
  by the one-time correction above.
