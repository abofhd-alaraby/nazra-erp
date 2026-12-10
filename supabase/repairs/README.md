# Repairs

SQL that had to be applied by hand on top of `supabase/migrations` to get a
working database. Replaying the migrations alone does not reproduce the live
schema; see `PROJECT_MAP.md` section 7 for why.

Apply in this order on a fresh project:

1. `create_approval_requests.sql` — table missing from the migrations
2. `fix_tenant2.sql` — idempotent `handle_new_user`, single default tenant
3. `fix_seed.sql` — assign `tenant_id` to seeded rows (accounts, categories, warehouses, roles, settings)
4. `fix_stats.sql` — `get_customer_stats` against a populated view
5. `fix_fiscal.sql` — `fiscal_periods.status` + sync trigger, dedupe periods
6. `fix_guard.sql` — allow derived total updates on posted journals
7. `fix_company.sql` — dedupe `company_settings`, unique index
8. `fix_po_items_policies.sql` — INSERT/UPDATE/DELETE policies on `purchase_order_items`
9. `fix_sequence_grants.sql` — USAGE on all sequences for authenticated/service_role. `anon` is deliberately excluded: the older version of this file granted it. Run it as `postgres`, or as a role that can alter `postgres` default privileges. `supabase/migrations/20261210400000_revoke_anon_on_public_sequences.sql` revokes that grant on the eight named numbering sequences; it has not been run on the published database, so a database that ran the older version of this file still needs it applied there.
10. `create_record_supplier_payment.sql` — RPC called by the app, absent from migrations
11. `sq_fixed.sql` — `save_quotation_with_items` with the correct enum cast

Also required, not in these files: `supplier_payments.payment_number` needs a
default (`PAY-YYYYMMDD-NNNN` from `payment_seq`).

## Added after the first end-to-end pass

12. `fix_account_balances.sql` — maintains `chart_of_accounts.current_balance`
    by account nature (debit-normal: debits minus credits; credit-normal:
    credits minus debits) through triggers on `journal_entries` and on
    `journals.is_posted`, plus a backfill.
13. `create_journal_for_purchase_invoice.sql` — adds the `GR_IR` (1250) and
    `VAT_RECEIVABLE` (1290) posting keys and the function that books
    DR GR/IR (subtotal minus discount), DR input VAT, CR AP (total).
14. `post_purchase_invoice_v2.sql` — replaces `post_purchase_invoice` so posting
    a purchase invoice also creates its journal entry.
