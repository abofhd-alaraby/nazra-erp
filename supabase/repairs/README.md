# Repairs

SQL that had to be applied by hand on top of `supabase/migrations`.

**Status as of 29 Dec 2026 — this file used to say that replaying the migrations
does not reproduce the live schema. That is no longer true for objects.** Every
table, view and function created by any file in this directory is also created
by a migration (`20261204072000_missing_objects_tables.sql`,
`20261204075100_missing_objects_functions_triggers.sql`,
`20261209131500_repo_sync_04_functions_stale_32.sql`, and the H-series). What
`db reset` builds is missing none of these objects by name.

What is still open is **which definition wins**, and that is not a documentation
question — it is a schema question. See "Known definition drift" below.

## What belongs here

Only one-time data work: backfills, dedupes, grants applied to a state that
exists on one database and cannot be expressed as a migration. A feature that
creates an object belongs in `supabase/migrations/`, because `db reset` never
reads this directory.

## Apply order (historical record)

**This list is a historical record — it documents what was run by hand. It is
not an install procedure. Do not run it on a database built from
`supabase/migrations/`: items 10 and 14 install definitions older than the ones
the migrations settle on.**

1. `create_approval_requests.sql` — superseded by `20261204072000_missing_objects_tables.sql`
2. `fix_tenant2.sql` — superseded by H01 (`20261228210000`), which defines `handle_new_user` as profile-only and removes the automatic tenant assignment
3. `fix_seed.sql` — assign `tenant_id` to seeded rows (data only). **Version 2:** every fill goes through `public.fill_tenant_id()`, which writes the change to `audit_trail`; there is no direct `UPDATE ... SET tenant_id` left. **Needs an owner connection (postgres via psql)** — the function's EXECUTE is revoked from `public`, `anon`, `authenticated` and `service_role`, so any other role fails loudly instead of passing silently.
4. `fix_stats.sql` — `get_customer_stats` (object exists in migrations; this is the version that was measured)
5. `fix_fiscal.sql` — `fiscal_periods.status` + sync trigger, dedupe periods
6. `fix_guard.sql` — allow derived total updates on posted journals
7. `fix_company.sql` — dedupe `company_settings`, unique index (data only)
8. `fix_po_items_policies.sql` — INSERT/UPDATE/DELETE policies on `purchase_order_items`
9. `fix_sequence_grants.sql` — USAGE on all sequences for authenticated/service_role/anon
10. `create_record_supplier_payment.sql` — **superseded, see drift 1**
11. `sq_fixed.sql` — `save_quotation_with_items` with the correct enum cast
12. `fix_account_balances.sql` — account balance triggers + backfill
13. `create_journal_for_purchase_invoice.sql` — `GR_IR` / `VAT_RECEIVABLE` posting keys
14. `post_purchase_invoice_v2.sql` — **superseded, see drift 2**

Also required, not in these files: `supplier_payments.payment_number` needs a
default (`PAY-YYYYMMDD-NNNN` from `payment_seq`).

## Known definition drift

These are measured against a database built from `supabase/migrations` only
(`supabase db reset` equivalent), not against production.

1. **`record_supplier_payment`** — this directory carries three versions
   (`create_`, `_idempotent`, `_with_journal`); by the order above
   `_with_journal` wins. The schema settles on a fourth definition from
   `20261205200000_supplier_balance_single_source.sql`, which contains both the
   journal posting and the idempotency guard. **No file here matches it.**

2. **`post_purchase_invoice`** — two versions here (`_v2`, `_with_3way_match`);
   by order `_with_3way_match` wins. The schema settles on
   `20261228190000_h13_three_way_gate.sql`, which adds the
   `app.writer = 'post_purchase_invoice'` guard. **No file here matches it.**

3. **`handle_new_user`** — two versions here (`fix_tenant2`,
   `handle_new_user_least_privilege`), both of which assign a tenant. H01
   (`20261228210000`) replaced it with a profile-only version and removed the
   automatic assignment, so both files here describe behaviour the schema no
   longer has. **Documentation drift, not schema drift** — the schema is the
   one that is correct for the one-user-one-company rule.

## Rule

A file here that is not a one-time data fix is a schema change that `db reset`
does not see. When one is found, it moves to `supabase/migrations/`; it does not
get a line in this list.
