# PROJECT_MAP — Nazra ERP (نظرة)

A map of what is in this repository, how the pieces fit, and what is known to be
missing or drifting. Written from the code plus a full re-deploy of the app on a
fresh Supabase project and Vercel (preview/test environment, December 2026).

## 1. What it is

A multi-tenant Arabic ERP SPA: customers, suppliers, products, inventory,
quotations, sales orders, invoices, purchase orders, goods receipts, purchase
invoices, payments/collections, expenses, treasury, chart of accounts, journal
entries, approvals, reports, KPIs, roles/permissions, admin tools.

Single-page app talking directly to Supabase (PostgREST + RPC) with a handful of
Deno Edge Functions for work that needs the service role (posting, PDF, approvals).

## 2. Stack

| Layer | What |
| --- | --- |
| Frontend | React 18 + TypeScript + Vite, TanStack Router (file routes in `src/routes`), shadcn/ui over Radix, Tailwind, react-hook-form + zod, recharts, @dnd-kit |
| Backend | Supabase: Postgres 17, RLS on every tenant table, PostgREST, RPC functions |
| Edge | Deno functions in `supabase/functions` (15 active) |
| Auth | Supabase Auth (email/password, Google via Lovable cloud auth), TOTP 2FA function |
| Hosting | Vercel (static build), Supabase (DB + functions) |
| PDF | client-side invoice rendering in `src/lib/pdf/invoiceV23`, font bundled under `public/__l5e/assets-v1/...` |

## 3. Layout

```
src/
  routes/            file-based routes; _app.* are the authenticated shell
  pages/             page components (some legacy: pages/quotes vs pages/quotations)
  components/        feature folders + ui/ (shadcn primitives)
  lib/
    repositories/    47 data-access modules (supabase queries, error mapping)
    services/        invoice, customer, supplier, inventory, payment, backup
    pdf/             invoice document builder + fonts
    integrations/supabase/  client + generated types
supabase/
  migrations/        182 SQL files (NOT idempotent — see §7)
  functions/         15 Deno edge functions + _shared (posting, cors, auth)
```

## 4. Runtime architecture

```
Browser (SPA)
  ├─ PostgREST  ──► tables with RLS ──► tenant_id = get_current_tenant()
  ├─ RPC        ──► post_*, record_*, check_section_permission, has_role
  └─ Edge Fn    ──► validate-invoice, approve-invoice, create-journal,
                    render-pdf, process-payment, stock-movement,
                    verify-totp, event-dispatcher, export-customers,
                    restore-backup, rollback-restore, log-event, og-image, mcp
```

Tenancy: every business table carries `tenant_id`. `get_current_tenant()` reads
`user_tenants` where `is_default = true` for `auth.uid()`. `has_role()` joins
`user_roles` on the same tenant. Section-level permissions come from
`role_section_permissions` via `check_section_permission()`; the `admin` role
short-circuits to true.

Approval flow: documents move draft → pending → approved. `approve-invoice`
blocks self-approval by design (the submitter cannot approve their own document),
so any end-to-end test needs two admin users.

## 5. Core flows

**Sales invoice**
1. `src/lib/services/invoiceService.ts` saves header + items.
2. "تقديم للموافقة" → status `pending`; an `approval_requests` row is created.
3. Second admin approves → `approve-invoice` edge function validates totals,
   calls `create-journal` → `journals` + `journal_entries`, sets status `approved`.
4. PDF preview/download is rendered client-side (`src/lib/pdf/invoiceV23`).

**Purchase cycle (verified end to end)**
`purchase_orders` → `goods_receipts` (post → `stock_movements`, stock in) →
`purchase_invoices` (post → three-way match PO ↔ receipt ↔ invoice) →
`supplier_payments` (RPC `record_supplier_payment`, updates `suppliers.current_balance`).

**Auth / tenant bootstrap**
`handle_new_user()` creates the profile, a default `user_tenants` row and a role;
it is idempotent (duplicate default rows previously broke `get_current_tenant()`).

## 6. Deployment (preview environment)

The full path is `docs/DEPLOYMENT_GUIDE.md`; every deploy gets a row in
`docs/deployment/DEPLOYMENT-LOG.md`. In short:

- Frontend: a host project pointed at this repo; `VITE_SUPABASE_URL` and
  `VITE_SUPABASE_PUBLISHABLE_KEY` (anon) come from the host environment.
- DB: the migrations are replayed with `psql` in filename order (260 files on
  2026-12-08 — `ls -1 supabase/migrations/*.sql | wc -l`), **then** the hand
  repairs in `supabase/repairs/`, in the order `supabase/repairs/README.md`
  gives. `supabase db push` is not the path: the history table does not match
  the files. `supabase/pending/` is applied only on an explicit decision.
- Edge functions: `npx supabase functions deploy`, with
  `SUPABASE_SERVICE_ROLE_KEY` set as a function secret.
- Auth: Site URL + redirect URLs must be the deployment domain, otherwise
  sign-in links bounce to localhost.
- After every migration: `DB_URL=... npm run check:grants`, then a row in the log.
- `supabase/config.toml` carries a `project_id` that is not necessarily the
  database you are deploying to. Pass the target explicitly.
- Drift between this file, the repo and the live database: `docs/deployment/DRIFT-MAP.md`.

## 7. Known drift: what the migrations do not give you

Replaying `supabase/migrations` from scratch does **not** reproduce the live
database. The files are not standalone either: applied to a plain Postgres
database, 22 of the first 30 already fail because they expect Supabase's own
`auth` schema and helper functions (`auth.users`, `has_role`, ...). A baseline
has to be built on a real Supabase project, not an empty database. Everything below was missing and had to be fixed by hand on the fresh
project (SQL kept alongside this file in the deployment workspace):

1. `get_customer_stats` returned nothing because the materialized view was empty.
2. Duplicate default `user_tenants` rows → `get_current_tenant()` ambiguous;
   fixed with a unique partial index + idempotent `handle_new_user`.
3. 27 `chart_of_accounts` rows plus categories, warehouses, roles, fiscal periods
   and company settings were created with `tenant_id = NULL` and were invisible.
4. `approval_requests` table was missing entirely (the UI reads it).
5. `fiscal_periods.status` column and its sync trigger were missing; duplicate
   periods had to be removed.
6. `prevent_posted_journal_mutation` blocked the derived totals update during
   posting (deadlock); relaxed to allow total-only updates.
7. `company_settings` had duplicates; unique index added.
8. `purchase_order_items` had a SELECT policy only — inserts were denied
   ("غير مصرّح بهذه العملية"). Added INSERT/UPDATE/DELETE policies.
9. Sequences (`goods_receipt_seq`, …) had no `USAGE` grant for `authenticated`,
   so any numbering trigger failed at insert.
10. RPC `record_supplier_payment` is called by `src/lib/services/supplierService.ts`
    but exists in no migration; a working implementation was written.
11. `supplier_payments.payment_number` is NOT NULL with no default and no trigger,
    so every payment insert failed; a `payment_seq`-based default was added.
12. RPC `save_quotation_with_items` casts the status to `document_status` while
    `quotations.status` is `quote_status`, so creating a quote always failed with
    a generic error. Fixed by casting to `quote_status`.
13. `chart_of_accounts.current_balance` was never maintained: journal entries
    were written correctly but every balance read 0. Fixed with
    `supabase/repairs/fix_account_balances.sql` — balances follow the account
    nature (debit-normal: debits minus credits; credit-normal: credits minus
    debits), kept by triggers and backfilled.

Lovable-specific asset paths (`/__l5e/assets-v1/...`) 404 off Lovable; the Cairo
font is bundled into `public/` at the same path so the PDF works elsewhere.

## 8. Orphans and pending

- **Two quotation stacks**: `src/pages/quotes` (route `/quotes`, legacy table
  `quotes`, has the draft → sent → accept/reject → convert flow) and
  `src/pages/quotations` (route `/quotations`, table `quotations`, no convert
  button). Quote → sales order works on `/quotes` once item 12 above is fixed;
  it is unreachable from `/quotations`.
- **Purchase invoices now post to the GL** (fixed): `post_purchase_invoice`
  calls `create_journal_for_purchase_invoice`, booking DR GR/IR (1250),
  DR input VAT (1290) and CR AP (2110). Verified end to end: posting
  PINV-20261204-0002 produced JRN-20261204-0004 (800/800) and moved the
  account balances.
- **`merge-customers`** was declared in `supabase/config.toml` with no source
  directory; removed so deploys stop failing.
- **`mcp` and `og-image`** functions look like platform/Lovable extras.
- `src/pages/admin/BackupPage.tsx` + `backupExportService`/`restore-backup` exist
  but are unverified.
- 2FA (`verify-totp`) is deployed and unverified.

## 9. Conventions

- Errors: repositories map Postgres codes to Arabic messages in
  `src/lib/repositories/_base.ts` (42501 → "غير مصرّح بهذه العملية").
- Numbers/dates: Arabic UI, EGP currency, `Africa/Cairo` business time.
- Every new table needs `tenant_id`, RLS, the four policies, a
  `set_tenant_id_default` trigger, and sequence grants — the migrations are not a
  reliable template for this.

## 10. Security/schema sync from the live database (Dec 4 2026)

Applied on the preview project (additive only, no deletions):

1. `supabase/repairs/fix_security_phase_a.sql` — RLS on `document_posting_log`
   (the only public table without it), tenant-scoped the two wide-open SELECT
   policies (`customers`, `customer_addresses`), tenant filter on
   `dispatcher_event_executions`, and REVOKE EXECUTE from `anon`/`public` on five
   SECURITY DEFINER functions (`create_journal_for_purchase_invoice`,
   `recalc_account_balance`, `record_supplier_payment`, and the two journal
   triggers), re-granted to `authenticated`/`service_role`.
2. `supabase/repairs/policies_from_live.sql` — 351 policies copied from the live
   schema dump (`nazra-live-schema-20261204`). Applied with errors logged; the
   only hard failures were the six policies for the two tables that did not exist
   yet. Policy count went 368 → 719 (live has ~730).
3. `supabase/repairs/add_customer_contacts_payment_promises.sql` + `_policies.sql`
   — the two tables that exist live but were missing here, with RLS enabled and
   their six policies.
4. `user_2fa_settings` stays (exists here, not in the live dump); 2FA is not
   enabled and nothing was deleted.

Verified after: zero public tables without RLS, and dashboard, customers,
invoices, purchase invoices, journals, reports, admin users and settings all load
with data and no permission errors.
